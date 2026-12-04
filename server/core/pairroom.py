"""Two members choose separately whether to join each original tea-room activity."""
from collections import defaultdict
from datetime import date
from zoneinfo import ZoneInfo

from django.utils import timezone

from .api import Problem, Unchanged, endpoint, payload
from .models import TeaParticipation


# Cards for a given date must keep their identity and wording. Append seasons,
# rather than changing or reordering these six prompts, when refreshing the deck.
DECK = {
    "question": [
        ("最近哪一刻觉得被你放在心上？", "各写一件具体的小事。"),
        ("如果明晚空出一小时，你想一起做什么？", "把一个愿意和对方尝试的小计划放进茶杯。"),
        ("哪一个寻常的家中声音，会让你想起对方？", "写下声音，以及你想到的那个场景。"),
        ("想把最近哪段小插曲留下来？", "记一件只属于你们的事。"),
        ("今天最希望对方理解哪一件小事？", "用自己的话写，长短都可以。"),
        ("下次在厨房碰头，你想为对方做什么？", "写一道菜，或一个只需几分钟的小动作。"),
    ],
    "quiz": [
        ("周末偶遇阵雨，你会选哪里？", ["窗边咖啡馆", "旧书店", "回家看电影"]),
        ("如果晚餐后还能停一站，你想去哪？", ["河边散步", "买小甜点", "唱一首歌"]),
        ("合照里你最想留下哪一幕？", ["自然大笑", "旅行远景", "一起做饭"]),
        ("收到空白明信片，你会先画什么？", ["第一次见面处", "家里的角落", "下次目的地"]),
        ("哪种约会节奏最合今天的心情？", ["随意漫步", "按计划出发", "窝在沙发"]),
        ("如果今晚当一回店主，你想开什么店？", ["甜品铺", "花店", "小面馆"]),
    ],
    "challenge": [
        ("各挑一首歌，一起听完", "轮流放一首今天想分享的歌。听完后，各留一句感受。"),
        ("给平凡的晚餐摆一次桌", "各选一个小细节，一起布置。完成后把喜欢的部分记下来。"),
        ("走十分钟，寻找同一种颜色", "先挑个颜色，一起出门散步或在家寻找。回来记下找到的东西。"),
        ("一起给照片写一行标题", "从共同回忆中选一张照片，各写一句自己的标题。"),
        ("交换一口新口味", "选一样两人都愿意尝的食物或饮料，再写下各自的口味感受。"),
        ("给下次见面留一个小惊喜", "一起准备一件力所能及的小事，分别记下最期待的瞬间。"),
    ],
}


def today():
    return timezone.localdate(timezone=ZoneInfo("Asia/Shanghai"))


def prompt(day, kind):
    deck = DECK[kind]
    title, content = deck[day.toordinal() % len(deck)]
    return {
        "id": f"{day}-{kind}", "round_date": day.isoformat(), "kind": kind, "title": title,
        "description": "先选自己的答案，再猜对方会选哪一个。" if kind == "quiz" else content,
        "options": content if kind == "quiz" else [],
    }


def visible_card(day, kind, rows, member):
    result = prompt(day, kind)
    mine = next((r for r in rows if r.member_id == member.id), None)
    other = next((r for r in rows if r.member_id != member.id), None)
    joined = bool(mine and mine.joined)
    peer_joined = bool(other and other.joined)
    revealed = bool(joined and peer_joined and mine.answer and other.answer)
    if mine and not joined:
        status = "skipped"
    elif revealed:
        status = "revealed"
    elif joined:
        status = "waiting" if mine.answer else "joined"
    else:
        status = "invited" if peer_joined else "available"
    result.update({
        "status": status, "partner_joined": peer_joined,
        "mine": {"joined": joined, "answered": bool(joined and mine.answer),
                 "answer": mine.answer if joined else "", "guess": mine.guess if joined else ""},
        "answers": [], "replies": [],
    })
    if revealed:
        result["answers"] = [{"author_id": row.member_id, "answer": row.answer, "guess": row.guess}
                             for row in (mine, other)]
        result["replies"] = [{"author_id": row.member_id, "text": row.reply} for row in (mine, other) if row.reply]
    return result


def grouped(space):
    rounds = defaultdict(list)
    for row in TeaParticipation.objects.filter(member__space=space).order_by("-day", "kind", "member_id"):
        rounds[(row.day, row.kind)].append(row)
    return rounds


def room_state(member, current_day):
    records = grouped(member.space)
    keys = [(current_day, kind) for kind in DECK]
    keys += [key for key, rows in records.items() if key[0] != current_day and
             any(r.joined or r.member_id == member.id for r in rows)]
    return {"cards": [visible_card(*key, records.get(key, []), member) for key in keys]}


def archive(space, member, personal):
    data = []
    for (day, kind), rows in grouped(space).items():
        if personal:
            row = next((r for r in rows if r.member_id == member.id and r.joined), None)
            if row:
                data.append({**prompt(day, kind), "mine": {"answer": row.answer, "guess": row.guess, "reply": row.reply}})
        else:
            card = visible_card(day, kind, rows, member)
            if card["status"] == "revealed":
                data.append({**prompt(day, kind), "answers": card["answers"], "replies": card["replies"]})
    return data


def text_field(body, key, limit):
    val = body.get(key)
    if not isinstance(val, str) or not 0 < len(val.strip()) <= limit:
        raise Problem(f"请填写 1 至 {limit} 字")
    return val.strip()


@endpoint("POST", versioned=True)
def interact(request, member, card_id, action):
    try:
        raw_day, kind = card_id.rsplit("-", 1)
        day = date.fromisoformat(raw_day)
        if kind not in DECK or raw_day != day.isoformat():
            raise ValueError()
    except ValueError:
        raise Problem("互动卡不存在", 404)
    if action not in {"join", "skip", "answer", "reply"}:
        raise Problem("互动操作不存在", 404)
    rows = list(TeaParticipation.objects.filter(member__space=member.space, day=day, kind=kind))
    if day != today() and not any(r.joined or r.member_id == member.id for r in rows):
        raise Problem("互动卡不存在", 404)
    mine = next((r for r in rows if r.member_id == member.id), None)
    body = payload(request)
    if action in {"join", "skip"}:
        joining = action == "join"
        if mine is not None and mine.joined == joining:
            return Unchanged({"ok": True})
        if mine is None:
            mine = TeaParticipation(member=member, day=day, kind=kind)
        mine.joined = joining
        mine.answer = mine.guess = mine.reply = ""
        mine.save()
        return {"ok": True}
    if not mine or not mine.joined:
        raise Problem("你还没有加入这张互动卡", 409)
    current = visible_card(day, kind, rows, member)
    if action == "reply":
        if current["status"] != "revealed":
            raise Problem("双方揭晓后可以留一句话", 409)
        reply = text_field(body, "text", 600)
        if mine.reply == reply:
            return Unchanged({"ok": True})
        mine.reply = reply
        mine.save(update_fields=["reply"])
        return {"ok": True}
    if kind == "challenge" and not current["partner_joined"]:
        raise Problem("等两人都愿意加入，再一起完成挑战", 409)
    answer = text_field(body, "answer", 600)
    guess = text_field(body, "guess", 100) if kind == "quiz" else ""
    if kind == "quiz" and (answer not in current["options"] or guess not in current["options"]):
        raise Problem("请选择卡片上的选项")
    if mine.answer:
        if (mine.answer, mine.guess) == (answer, guess):
            return Unchanged({"ok": True})
        raise Problem("这张卡已经交过答案", 409)
    mine.answer, mine.guess = answer, guess
    mine.save(update_fields=["answer", "guess"])
    return {"ok": True}
