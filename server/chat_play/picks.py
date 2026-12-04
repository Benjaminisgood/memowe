"""Two-seat meal voting and a guessing game sourced from a visible chat message."""
import hashlib
import secrets
import unicodedata
import uuid

from core.api import Problem
from core.models import Message


def _short_text(value, limit, label):
    if not isinstance(value, str) or not (1 <= len(value.strip()) <= limit):
        raise Problem(f"{label}请填写 1 至 {limit} 个字")
    text = value.strip()
    if any(unicodedata.category(char) in {"Cc", "Cs"} for char in text):
        raise Problem(f"{label}请填写一行文字")
    return text


def _dish_key(text):
    return unicodedata.normalize("NFKC", text).casefold()


def _menu(state):
    menu = {}
    for seat in ("1", "2"):
        for dish in state["picks"].get(seat, []):
            menu.setdefault(_dish_key(dish), dish)
    return menu


def _dinner_result(state):
    available = {key: value for key, value in _menu(state).items() if key not in state["vetoes"].values()}
    if not available:
        return ""
    counts = [_dish_key(dish) for dishes in state["picks"].values() for dish in dishes]
    # Prefer a mutual nomination. Draw once from a fixed seed to break ties equally.
    def ranking(key):
        draw = hashlib.sha256(f"{state['seed']}:{key}".encode()).digest()
        return counts.count(key), draw
    return available[max(available, key=ranking)]


def _source(member, key):
    try:
        key = uuid.UUID(str(key))
    except (TypeError, ValueError, AttributeError):
        return None
    return Message.objects.filter(id=key, space_id=member.space_id, withdrawn=False).values_list("text", flat=True).first()


def _original(member, state):
    text = _source(member, state["source_id"])
    if text and hashlib.sha256(text.encode()).hexdigest() == state["digest"]:
        return text
    return None


def start(kind, member, data):
    if kind == "dinner":
        return {"phase": "picking", "seed": secrets.token_hex(16), "picks": {}, "vetoes": {}}
    if kind != "guess":
        raise Problem("未知玩法")
    text = _source(member, data.get("source_id"))
    if not text:
        raise Problem("原消息已撤回或无法查看", 404)
    prefix = data.get("prefix")
    if (not isinstance(prefix, str) or not prefix.strip() or not text.startswith(prefix)
            or not text[len(prefix):].strip()):
        raise Problem("请选择要保留的开头，至少留一个字让对方猜")
    return {"phase": "guessing", "owner": member.slot, "source_id": str(data["source_id"]),
            "cut": len(prefix), "digest": hashlib.sha256(text.encode()).hexdigest()}


def _dinner_action(member, state, action, data):
    seat = str(member.slot)
    if action == "pick":
        choices = data.get("options")
        if not isinstance(choices, list) or len(choices) != 2:
            raise Problem("请写下两种想吃的东西")
        options = [_short_text(dish, 60, "候选") for dish in choices]
        if _dish_key(options[0]) == _dish_key(options[1]):
            raise Problem("两种候选请各写一个")
        if state["picks"].get(seat) == options:
            return state
        if state["phase"] != "picking" or seat in state["picks"]:
            raise Problem("你已经提交过这轮候选", 409)
        picks = {**state["picks"], seat: options}
        return {**state, "phase": "voting" if len(picks) == 2 else "picking", "picks": picks}
    if action == "veto":
        key = _dish_key(_short_text(data.get("option"), 60, "候选"))
        if state["vetoes"].get(seat) == key:
            return state
        if state["phase"] != "voting" or seat in state["vetoes"]:
            raise Problem("现在不能再划掉候选", 409)
        if key not in _menu(state):
            raise Problem("请选择名单上的候选")
        vetoes = {**state["vetoes"], seat: key}
        return {**state, "phase": "done" if len(vetoes) == 2 else "voting", "vetoes": vetoes}
    raise Problem("未知的选餐操作")


def act(kind, member, state, action, data):
    if not state:
        raise Problem("请先开始一轮", 409)
    if kind == "dinner":
        return _dinner_action(member, state, action, data)
    if kind != "guess" or action != "guess":
        raise Problem("未知的竞猜操作")
    if _original(member, state) is None:
        raise Problem("这道题的原消息已撤回或更改", 409)
    if member.slot == state["owner"]:
        raise Problem("这道题等对方来猜", 403)
    answer = _short_text(data.get("answer"), 240, "猜的答案")
    if state.get("answer") == answer:
        return state
    if state["phase"] != "guessing":
        raise Problem("这道题已经揭晓", 409)
    return {**state, "phase": "done", "answer": answer}


def view(kind, member, state):
    if not state:
        return {}
    if kind == "dinner":
        seat = str(member.slot)
        other = "2" if member.slot == 1 else "1"
        phase, picks, vetoes = state["phase"], state["picks"], state["vetoes"]
        result = {"phase": phase, "my_options": picks.get(seat, []), "partner_picked": other in picks}
        if phase in {"voting", "done"}:
            menu = _menu(state)
            result.update(options=list(menu.values()), my_veto=menu.get(vetoes.get(seat)), partner_voted=other in vetoes)
        if phase == "done":
            result.update(winner=_dinner_result(state), eliminated=[value for key, value in menu.items() if key in vetoes.values()])
        return result
    if kind != "guess":
        raise Problem("未知玩法")
    text = _original(member, state)
    if text is None:
        return {"phase": "done", "withdrawn": True}
    result = {"phase": state["phase"], "mine": member.slot == state["owner"], "prefix": text[:state["cut"]]}
    if state["phase"] == "done":
        result.update(original=text, answer=state["answer"])
    return result
