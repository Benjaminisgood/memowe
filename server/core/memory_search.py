"""Search the couple's shared records."""
import hashlib
import json
import re
import unicodedata
import uuid
from collections import Counter
from math import log

from django.db.models import Prefetch
from rest_framework import serializers

from .api import Problem, endpoint, parsed
from .models import Contribution

LOOKUP_LIMIT = 12
STATUS = {"planned": "已约定", "done": "已发生", "journal": "手记", "cancelled": "已取消"}
WORDS = re.compile(r"[\u3400-\u9fff]+|[^\W_\u3400-\u9fff]+", re.UNICODE)
FILLER = {"上次", "我们", "那个", "那家", "哪里", "一下", "什么", "么名", "名字", "叫什", "的是", "记得"}


class Question(serializers.Serializer):
    question = serializers.CharField(max_length=240)


def terms(text):
    words = set()
    for word in WORDS.findall(unicodedata.normalize("NFKC", text).casefold()):
        if len(word) > 1 and "\u3400" <= word[0] <= "\u9fff":
            words.update(word[i:i + 2] for i in range(len(word) - 1))
        else:
            words.add(word)
    return words


def context_links(space, entry):
    for place in entry.places:
        yield "place", uuid.uuid5(space.id, "place:" + place), place
    for person in entry.people:
        yield "person", person["id"], person["name"]


def linked_titles(space, activities):
    return {f"{kind}/{key}": title for entry in activities for kind, key, title in context_links(space, entry)}


def records(space):
    shared = space.activities.filter(withdrawn=False).prefetch_related(Prefetch(
        "contributions", queryset=Contribution.objects.filter(withdrawn=False).exclude(text="")
        .order_by("id").only("text", "activity_id"), to_attr="shared_text",
    )).order_by("-date", "id")
    related = {}

    def card(kind, key, title):
        return related.setdefault((kind, str(key)), {
            "kind": kind, "key": f"{kind}/{key}", "title": title, "date": "", "lines": [],
        })

    for entry in shared:
        date = entry.date.isoformat() if entry.date else ""
        label = " · ".join(filter(None, (date, STATUS.get(entry.status), entry.title)))
        people = "、".join(f"{p['name']}（{p['role']}）" if p.get("role") else p["name"] for p in entry.people)
        places = "、".join(entry.places)
        details = " · ".join(filter(None, (label, places, people)))
        row = card("activity", entry.id, entry.title)
        row.update(date=date, lines=[details, *([entry.body] if entry.body else []), *(c.text for c in entry.shared_text)])
        for kind, key, title in context_links(space, entry):
            linked = card(kind, key, title)
            linked["lines"].append(details)
            linked["date"] = max(date, linked["date"])
    for note in space.npc_notes.filter(visible=True).values("npc_id", "text"):
        npc = related.get(("person", str(note["npc_id"])))
        if npc:
            npc["lines"].append(note["text"])
    return related.values()


def excerpt(line, matches):
    if len(line) <= 180:
        return line
    normalized = line.casefold()
    first = min((pos for word in matches if (pos := normalized.find(word)) >= 0), default=0)
    start = min(max(0, first - 38), len(line) - 180)
    return ("…" if start else "") + line[start:start + 180] + ("…" if start + 180 < len(line) else "")


def lookup(space, question):
    query = terms(question)
    query = query - FILLER or query
    if not query:
        return []
    docs, frequency = [], Counter()

    def matches(line):
        # A one-character Chinese name or search should also match within a word.
        return (terms(line) & query) | {w for w in query if len(w) == 1 and w in line.casefold()}

    for row in records(space):
        title_terms = matches(row["title"])
        passages = [(line, matches(line)) for line in row["lines"]]
        found = title_terms.union(*(seen for _, seen in passages))
        docs.append((row, title_terms, passages, found))
        frequency.update(found)

    weights = {w: 1 + log((1 + len(docs)) / (1 + frequency[w])) for w in query}
    ranked = []
    for row, title_terms, passages, found in docs:
        if not found:
            continue
        def score(words):
            return sum(weights[w] for w in words)

        matching = [pair for pair in passages if pair[1]]
        top = sorted(matching or passages[:1], key=lambda pair: score(pair[1]), reverse=True)[:3]
        snippets = list(dict.fromkeys(excerpt(line, seen) for line, seen in top))
        source = {k: row[k] for k in ("kind", "key", "title", "date")}
        source["excerpt"] = "\n".join(snippets)
        source["version"] = hashlib.sha256(json.dumps(source, ensure_ascii=False).encode()).hexdigest()
        rank = score(found) + 1.5 * score(title_terms) + max((score(seen) for _, seen in top), default=0)
        ranked.append((rank, row["date"], source))
    ranked.sort(key=lambda row: (row[0], row[1]), reverse=True)
    return [row[2] for row in ranked[:LOOKUP_LIMIT]]


@endpoint("POST", read_only=True)
def search(request, member):
    return {"sources": lookup(member.space, parsed(Question, request)["question"])}


def selected(space, question, references):
    results = {s["key"]: s for s in lookup(space, question)}
    if len({ref["key"] for ref in references}) != len(references):
        raise Problem("来源重复")
    chosen = []
    for ref in references:
        item = results.get(ref["key"])
        if not item or item["version"] != ref["version"]:
            raise Problem("来源已更新或撤回，请重新查找", 409)
        chosen.append(item)
    return chosen


@endpoint("POST", read_only=True)
def answer(request, member):
    raise Problem("请更新客户端，在双人聊天中 @AI 提问。", 410)
