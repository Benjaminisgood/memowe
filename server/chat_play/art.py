"""The couple's turn-taking drawing board and private code words."""
import base64
import binascii
import uuid
from io import BytesIO

from django.core.files.uploadedfile import SimpleUploadedFile
from mutagen.mp4 import Atoms, MP4Info

from core.api import Problem
from core.models import Message
from core.stickers import validate_sticker
from core.voice_notes import voice_bytes


COLORS = ("ink", "blue", "berry", "leaf", "sun", "grape")
MAX_STROKES = 64
MAX_POINTS = 96
MAX_RULES = 8
MAX_SOUND_BYTES = 256 * 1024


def _id(value):
    try:
        return str(uuid.UUID(str(value)))
    except (ValueError, AttributeError):
        raise Problem("这条暗号或消息的编号无效")


def _find_rule(state, rule_id):
    key = _id(rule_id)
    for rule in state.get("rules", []):
        if rule["id"] == key:
            return rule
    raise Problem("这条暗号已经移除", 404)


def _audio(value):
    if not isinstance(value, str) or len(value) > 4 * ((MAX_SOUND_BYTES + 2) // 3):
        raise Problem("暗号录音上限为 256 KiB", 413)
    try:
        raw = base64.b64decode(value, validate=True)
    except (ValueError, binascii.Error):
        raise Problem("录音编码无效")
    if len(raw) > MAX_SOUND_BYTES:
        raise Problem("暗号录音上限为 256 KiB", 413)
    raw = voice_bytes(SimpleUploadedFile("code.m4a", raw))
    # The shared decoder already verifies the AAC stream. Apply the shorter
    # limit for a sound attached to a one-tap reaction.
    source = BytesIO(raw)
    if MP4Info(Atoms(source), source).length > 12.30:
        raise Problem("暗号录音最多十二秒")
    return value


def _phrase(value):
    if not isinstance(value, str) or not 1 <= len(value.strip()) <= 48 or any(
        ord(char) < 32 for char in value
    ):
        raise Problem("暗号请写成 1 至 48 个字的一行短句")
    return value.strip()


def _drawing(member, state, action, data):
    if state.get("phase") != "drawing":
        raise Problem("这幅画已结束或尚未开始", 409)
    lines = state["strokes"]
    if action == "finish":
        if len(lines) < 2:
            raise Problem("等两个人都添过一笔，就可以完成这幅画", 409)
        return {**state, "phase": "done"}
    if action == "undo":
        if not lines or lines[-1]["slot"] != member.slot:
            raise Problem("只能撤销自己刚画的最后一笔", 409)
        return {**state, "turn_slot": member.slot, "strokes": lines[:-1]}
    if action != "stroke":
        raise Problem("没有这项接画操作")
    if member.slot != state["turn_slot"]:
        raise Problem("轮到对方添一笔了", 409)
    points = data.get("points")
    if not isinstance(points, list) or not 1 <= len(points) <= MAX_POINTS or any(
        not isinstance(pair, list) or len(pair) != 2 or any(type(x) is not int or not 0 <= x <= 1000 for x in pair)
        for pair in points
    ):
        raise Problem("笔迹超出画布或过长")
    if data.get("color") not in COLORS:
        raise Problem("请选择画板上的颜色")
    stroke = {"slot": member.slot, "color": data["color"], "points": points}
    return {"phase": "done" if len(lines) + 1 == MAX_STROKES else "drawing",
            "turn_slot": 3 - member.slot, "strokes": [*lines, stroke]}


def _source(member, rule, source_id):
    return Message.objects.filter(space=member.space, id=source_id, withdrawn=False, is_edit_notice=False,
                                  text=rule["phrase"]).values_list("author__slot", flat=True).first()


def _codes(member, state, action, data):
    rules = state.get("rules", [])
    if action in ("add", "edit"):
        prior = _find_rule(state, data.get("id")) if action == "edit" else None
        if prior and prior["owner_slot"] != member.slot:
            raise Problem("只有设置暗号的人可以修改它", 403)
        if not prior and len(rules) >= MAX_RULES:
            raise Problem("暗号簿已经有八句了，可以先移除旧暗号", 409)
        phrase = _phrase(data.get("phrase"))
        if any(rule["phrase"] == phrase and rule != prior for rule in rules):
            raise Problem("这句暗号已经用过了", 409)
        sticker = data.get("sticker_id")
        if not isinstance(sticker, str):
            raise Problem("请选择一个双人表情")
        sticker = validate_sticker(member.space, sticker)
        audio = prior.get("audio") if prior else None
        if "audio" in data:
            audio = None if data["audio"] is None else _audio(data["audio"])
        rule = {"id": prior["id"] if prior else str(uuid.uuid4()), "owner_slot": member.slot,
                "phrase": phrase, "sticker_id": sticker, "audio": audio}
        updated = [rule if item == prior else item for item in rules] if prior else [*rules, rule]
        event = state.get("event")
        if prior and event and event["rule_id"] == prior["id"]:
            event = None
        return {**state, "rules": updated, "event": event}
    rule = _find_rule(state, data.get("id"))
    if action == "remove":
        if rule["owner_slot"] != member.slot:
            raise Problem("只能移除自己设置的暗号", 403)
        event = state.get("event")
        return {**state, "rules": [item for item in rules if item != rule],
                "event": None if event and event["rule_id"] == rule["id"] else event}
    if action == "tap":
        source = _id(data.get("source_id"))
        sender = _source(member, rule, source)
        if sender is None:
            raise Problem("原消息已撤回，或与这句暗号不一致", 404)
        event = state.get("event")
        if not event or event["source_id"] != source or event["rule_id"] != rule["id"]:
            event = {"source_id": source, "source_slot": sender, "rule_id": rule["id"], "reacted_by": []}
        return {**state, "event": {**event, "reacted_by": sorted({*event["reacted_by"], member.slot})}}
    raise Problem("没有这项暗号操作")


def start(kind, member, data):
    if kind == "draw":
        return {"phase": "drawing", "turn_slot": member.slot, "strokes": []}
    return {"phase": "ready", "rules": [], "event": None}


def act(kind, member, state, action, data):
    return _drawing(member, state, action, data) if kind == "draw" else _codes(member, state, action, data)


def view(kind, member, state):
    if kind == "draw" or not state:
        return state
    rules = [{**{k: rule[k] for k in ("id", "owner_slot", "phrase", "sticker_id")},
              "has_sound": bool(rule.get("audio"))} for rule in state.get("rules", [])]
    event = state.get("event")
    if event:
        rule = next((rule for rule in rules if rule["id"] == event["rule_id"]), None)
        if not rule or _source(member, rule, event["source_id"]) is None:
            event = None
    return {**state, "rules": rules, "event": event}


def sound(member, state, code_id):
    rule = _find_rule(state, code_id)
    if not rule.get("audio"):
        raise Problem("这句暗号没有录音", 404)
    return rule["audio"]
