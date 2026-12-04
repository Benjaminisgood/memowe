from datetime import timedelta
from uuid import UUID

from django.utils import timezone
from core.api import Problem, endpoint, payload
from core.models import Message
from . import intents
from .models import PlayRoom, room_summary

KINDS = ("dinner", "code", "wishes", "draw", "listen", "guess")
SEMANTIC = {"dinner", "wishes", "listen"}


def handler(kind):
    if kind in ("dinner", "guess"):
        from . import picks
        return picks
    if kind in ("code", "draw"):
        from . import art
        return art
    from . import wishes
    return wishes


def kind_of(data):
    kind = data.get("kind")
    if kind not in KINDS:
        raise Problem("找不到这个聊天插件", 404)
    return kind


def checked_id(value):
    try:
        return UUID(str(value))
    except (ValueError, TypeError):
        raise Problem("无效的消息编号")


def prefs(room, slot):
    return room.preferences.get(str(slot), {}) if room else {}


def shared(room):
    return all(prefs(room, slot).get("enabled") for slot in (1, 2))


def meta(room, member, source_visible=True):
    me, other = prefs(room, member.slot), prefs(room, 3 - member.slot)
    allowed = bool(shared(room))
    summary = room.summary if allowed else {}
    return {"enabled": bool(me.get("enabled")), "partner_enabled": bool(other.get("enabled")),
            "recognition": bool(me.get("since")), "both_recognize": bool(allowed and me.get("since") and other.get("since")),
            "active": bool(summary.get("active") and (source_visible or room.kind != "guess")),
            "acknowledged": bool(summary.get("acknowledged")),
            "has_result": bool(summary.get("has_result") and source_visible),
            "has_event": bool(summary.get("source_id") and room.kind == "code" and source_visible),
            "revision": room.revision if room else 0}


def detail(room, kind, member):
    state = handler(kind).view(kind, member, room.state) if shared(room) and room.state else {}
    source_visible = not state.get("withdrawn") and (kind != "code" or bool(state.get("event")))
    return {**meta(room, member, source_visible), "kind": kind, "state": state}


def get_room(member, kind):
    return PlayRoom.objects.filter(space_id=member.space_id, kind=kind).first()


@endpoint("GET", read_only=True, broadcast=False)
def overview(request, member):
    rows = PlayRoom.objects.filter(space_id=member.space_id).only("kind", "preferences", "revision", "summary")
    rooms = {row.kind: row for row in rows}
    sources = {kind: row.summary["source_id"] for kind, row in rooms.items() if shared(row) and row.summary.get("source_id")}
    visible = {str(key) for key in Message.objects.filter(space_id=member.space_id, id__in=sources.values(),
                                                          withdrawn=False).values_list("id", flat=True)}
    flags = {kind: meta(rooms.get(kind), member, kind not in sources or sources[kind] in visible) for kind in KINDS}
    codes = rooms.get("code")
    rules = codes.summary.get("codes", []) if shared(codes) else []
    return {"plugins": flags, "codes": rules}


@endpoint("POST", read_only=True, broadcast=False)
def state(request, member):
    kind = kind_of(payload(request))
    return detail(get_room(member, kind), kind, member)


@endpoint("POST", broadcast=False)
def preference(request, member):
    data = payload(request)
    kind = kind_of(data)
    enabled = data.get("enabled")
    recognize = data.get("recognition")
    if type(enabled) is not bool or (recognize is not None and type(recognize) is not bool):
        raise Problem("请选择插件开关")
    room = get_room(member, kind)
    if not room and not enabled:
        return detail(None, kind, member)
    if room is None:
        room = PlayRoom(space=member.space, kind=kind)
    previous = prefs(room, member.slot)
    since = previous.get("since")
    if not enabled or kind not in SEMANTIC or recognize is False:
        since = None
    elif recognize and not since:
        since = timezone.now().isoformat()
    mine = {"enabled": enabled, "since": since}
    if previous != mine:
        room.preferences[str(member.slot)] = mine
        if not enabled:
            if kind not in ("code", "wishes"):
                room.state = {}
            elif kind == "code" and room.state:
                room.state["event"] = None
        room.revision += 1
        room.summary = room_summary(kind, room.state)
        room.save()
    return detail(room, kind, member)


@endpoint("POST", broadcast=False)
def change(request, member):
    data = payload(request)
    kind = kind_of(data)
    room = get_room(member, kind)
    if not shared(room):
        raise Problem("等两人都开启这个插件后再开始", 403)
    if type(data.get("revision")) is not int or data["revision"] != room.revision:
        raise Problem("对方刚刚更新了面板，请按最新状态再试", 409)
    action, fields = data.get("action"), data.get("data", {})
    if not isinstance(action, str) or not isinstance(fields, dict):
        raise Problem("无效的插件操作")
    plugin = handler(kind)
    if action == "start":
        if room.state and (kind in ("code", "wishes") or plugin.view(kind, member, room.state).get("phase") != "done"):
            raise Problem("这个面板已开始，请继续当前一轮", 409)
        new = plugin.start(kind, member, fields)
    else:
        if not room.state:
            raise Problem("请先打开这一轮互动", 409)
        new = plugin.act(kind, member, room.state, action, fields)
    room.state = new
    room.revision += 1
    room.summary = room_summary(kind, new)
    room.save(update_fields=["state", "summary", "revision"])
    return detail(room, kind, member)


@endpoint("POST", read_only=True, broadcast=False)
def sound(request, member):
    from . import art
    room = get_room(member, "code")
    if not shared(room) or not room.state:
        raise Problem("这个暗号不可用", 404)
    return {"audio": art.sound(member, room.state, str(checked_id(payload(request).get("code_id"))))}


@endpoint("POST", read_only=True, broadcast=False)
def recognize(request, member):
    ids = payload(request).get("ids")
    if not isinstance(ids, list) or len(ids) > 16:
        raise Problem("请选择本次新收到的消息")
    ids = [checked_id(i) for i in ids]
    windows = {}
    for row in PlayRoom.objects.filter(space_id=member.space_id, kind__in=SEMANTIC).only("kind", "preferences"):
        if shared(row) and all(prefs(row, s).get("since") for s in (1, 2)):
            windows[row.kind] = max(prefs(row, s)["since"] for s in (1, 2))
    matches = []
    if windows:
        for msg in Message.objects.filter(space_id=member.space_id, id__in=ids, withdrawn=False, is_edit_notice=False,
                                           created_at__gte=timezone.now()-timedelta(minutes=15)).only(
                                               "id", "author_id", "created_at", "text").order_by("seq"):
            allowed = {kind for kind, since in windows.items() if msg.created_at.isoformat() >= since and
                       (kind != "listen" or msg.author_id == member.id)}
            for kind, intent in intents.suggestions(msg.text[:4000], allowed):
                matches.append({"id": str(msg.id), "kind": kind, "intent": intent})
    return {"matches": matches}
