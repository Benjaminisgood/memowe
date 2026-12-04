"""Shared wish jar and listening card. Only references to original chat are stored."""
from secrets import choice
from uuid import UUID

from core.api import Problem
from core.models import Message


NEEDS = ("listen", "advice", "company")


def _source_id(data):
    try:
        return str(UUID(data["source_id"]))
    except (AttributeError, KeyError, TypeError, ValueError):
        raise Problem("请选择一条聊天原话")


def _sources(member, keys):
    return Message.objects.filter(space_id=member.space_id, id__in=keys, withdrawn=False).exclude(text="")


def _add(member, state, data):
    key = _source_id(data)
    author = _sources(member, [key]).values_list("author_id", flat=True).first()
    if author is None:
        raise Problem("这条原话已撤回或无法查看", 404)
    if any(item["source_id"] == key for item in state["items"]):
        return state
    item = {"source_id": key, "author_id": str(author), "fulfilled": False}
    return {**state, "items": [*state["items"], item]}


def start(kind, member, data):
    if kind == "wishes":
        state = {"phase": "active", "items": [], "drawn_id": None}
        return _add(member, state, data) if "source_id" in data else state
    if kind == "listen" and data.get("need") in NEEDS:
        return {"phase": "active", "initiator": member.slot, "need": data["need"], "acknowledged": False}
    raise Problem("请选择你现在需要的陪伴")


def _wish_action(member, state, action, data):
    if action == "add":
        return _add(member, state, data)
    if action == "draw":
        pending = [item["source_id"] for item in state["items"] if not item["fulfilled"]]
        candidates = [str(key) for key in _sources(member, pending).values_list("id", flat=True)]
        if not candidates:
            raise Problem("罐子里还没有待实现的愿望", 409)
        if len(candidates) > 1 and state.get("drawn_id") in candidates:
            candidates.remove(state["drawn_id"])
        return {**state, "drawn_id": choice(candidates)}
    if action == "fulfill":
        key = _source_id(data)
        if not any(item["source_id"] == key for item in state["items"]) or not _sources(member, [key]).exists():
            raise Problem("这条愿望已无法查看", 404)
        return {**state, "items": [
            {**item, "fulfilled": True} if item["source_id"] == key else item for item in state["items"]
        ]}
    raise Problem("未知的愿望操作")


def act(kind, member, state, action, data):
    if not state:
        raise Problem("请先打开这项互动", 409)
    if kind == "wishes":
        return _wish_action(member, state, action, data)
    if kind != "listen":
        raise Problem("未知玩法")
    if action == "end" and member.slot == state["initiator"]:
        return {**state, "phase": "done"}
    if action == "ack" and state["phase"] == "active" and member.slot != state["initiator"]:
        return {**state, "acknowledged": True}
    raise Problem("这张陪伴卡不允许这样操作", 403)


def view(kind, member, state):
    if not state or kind != "wishes":
        return state
    keys = [item["source_id"] for item in state["items"]]
    sources = {
        str(row["id"]): row for row in _sources(member, keys).values("id", "text", "author__name")
    }
    items = [
        {**item, "text": sources[key]["text"], "author_name": sources[key]["author__name"]}
        for item in state["items"] if (key := item["source_id"]) in sources
    ]
    drawn = state.get("drawn_id")
    return {**state, "items": items, "drawn_id": drawn if drawn in sources else None}
