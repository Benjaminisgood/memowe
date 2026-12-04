"""Validated model tools used by the chat agent. Mutations are committed from reviewed drafts."""
import hashlib
import json
import math
import re
import uuid

import requests
from django.conf import settings

from .api import Problem, set_activity_fields
from .exhibit_model import build_glb
from . import chat_edits
from .models import Activity, Message, MuseumExhibit
from .venues import record

TOOLS = {"journal": "write_journal", "exhibit": "build_exhibit"}
SHAPES = ["box", "cylinder", "sphere"]
TITLE_LIMIT = 100
DESCRIPTION_LIMIT = 1200
PART_LIMIT = 16
TEXT_LIMIT = 12000


def selected_messages(member, ids):
    if len(set(ids)) != len(ids):
        raise Problem("所选消息有重复")
    rows = list(Message.objects.filter(space_id=member.space_id, id__in=ids, withdrawn=False)
                .order_by("seq").values("id", "author_id", "text", "created_at"))
    if len(rows) != len(ids) or any(not row["text"].strip() for row in rows):
        raise Problem("部分所选消息已撤回、没有文字或无法查看", 409)
    if sum(len(row["text"]) for row in rows) > TEXT_LIMIT:
        raise Problem("所选文字超过 12000 字，请减少消息")
    return rows


def fingerprint(rows):
    contents = [(str(row["id"]), row["text"]) for row in rows]
    return hashlib.sha256(json.dumps(contents, ensure_ascii=False).encode()).hexdigest()


def vector_schema(low, high):
    return {"type": "array", "minItems": 3, "maxItems": 3,
            "items": {"type": "number", "minimum": low, "maximum": high}}


def tool_schema(tool):
    fields = {"title": {"type": "string", "minLength": 1, "maxLength": TITLE_LIMIT},
              "description": {"type": "string", "minLength": 1, "maxLength": DESCRIPTION_LIMIT}}
    instruction = "根据聊天中提到的事实写一段中文手记，区分计划和已经发生的事。"
    if tool == "exhibit":
        instruction = "从聊天挑一个有共同意义的物件，写展签并用彩色几何体搭成可辨认的三维小模型。Y 轴向上，尺寸为各轴全长。"
        part = {"shape": {"type": "string", "enum": SHAPES},
                "color": {"type": "string", "pattern": "^#[0-9A-Fa-f]{6}$"},
                "position": vector_schema(-3, 3), "size": vector_schema(.05, 4)}
        fields["parts"] = {"type": "array", "minItems": 1, "maxItems": PART_LIMIT,
                           "items": {"type": "object", "properties": part, "required": list(part),
                                     "additionalProperties": False}}
    return {"type": "function", "function": {
        "name": TOOLS[tool], "description": instruction,
        "parameters": {"type": "object", "properties": fields, "required": list(fields), "additionalProperties": False}}}


def valid_vector(value, low, high):
    return (isinstance(value, list) and len(value) == 3 and
            all(type(n) in (int, float) and low <= n <= high and math.isfinite(n) for n in value))


def validated_arguments(tool, args):
    invalid = Problem("模型返回的工具参数无效，请重试", 502)
    fields = {"title", "description", "parts"} if tool == "exhibit" else {"title", "description"}
    if not isinstance(args, dict) or set(args) != fields:
        raise invalid
    for field, limit in (("title", TITLE_LIMIT), ("description", DESCRIPTION_LIMIT)):
        value = args[field]
        if not isinstance(value, str) or not 1 <= len(value.strip()) <= limit or "\x00" in value:
            raise invalid
        # Reject unpaired surrogate escapes before they reach JSON responses or the database.
        try:
            value.encode("utf-8")
        except UnicodeEncodeError:
            raise invalid
        args[field] = value.strip()
    if tool == "exhibit":
        parts = args["parts"]
        if not isinstance(parts, list) or not 1 <= len(parts) <= PART_LIMIT:
            raise invalid
        for part in parts:
            if (not isinstance(part, dict) or set(part) != {"shape", "color", "position", "size"}
                    or part["shape"] not in SHAPES or not isinstance(part["color"], str)
                    or not re.fullmatch(r"#[a-fA-F0-9]{6}", part["color"])
                    or not valid_vector(part["position"], -3, 3) or not valid_vector(part["size"], .05, 4)):
                raise invalid
    return args


def call_function(schema, data, instruction):
    if not settings.CHAT_AGENT_URL or not settings.CHAT_AGENT_MODEL:
        raise Problem("聊天 AI 尚未配置，请让服务管理员连接模型后重试", 503)
    headers = {"Authorization": "Bearer " + settings.CHAT_AGENT_TOKEN} if settings.CHAT_AGENT_TOKEN else {}
    body = {"model": settings.CHAT_AGENT_MODEL, "messages": [
        {"role": "system", "content": instruction},
        {"role": "user", "content": json.dumps(data, ensure_ascii=False)}],
        "tools": [schema], "tool_choice": {"type": "function", "function": {"name": schema["function"]["name"]}}}
    try:
        with requests.post(settings.CHAT_AGENT_URL, headers=headers, json=body, timeout=(4, 25),
                           allow_redirects=False, stream=True) as response:
            if not 200 <= response.status_code < 300:
                raise Problem("聊天 AI 服务暂时无法生成草稿，请稍后重试", 502)
            raw = bytearray()
            for chunk in response.iter_content(8192):
                raw.extend(chunk)
                if len(raw) > 128 * 1024:
                    raise Problem("模型返回内容过长，请重试", 502)
        calls = json.loads(raw)["choices"][0]["message"]["tool_calls"]
        if (not isinstance(calls, list) or len(calls) != 1 or calls[0]["type"] != "function"
                or calls[0]["function"]["name"] != schema["function"]["name"]):
            raise ValueError
        args = json.loads(calls[0]["function"]["arguments"])
        if not isinstance(args, dict):
            raise ValueError
    except requests.RequestException as exc:
        raise Problem("暂时无法连接聊天 AI 服务，请稍后重试", 503) from exc
    except (ValueError, TypeError, KeyError, IndexError, RecursionError) as exc:
        raise Problem("模型没有返回所选工具的有效草稿，请重试", 502) from exc
    return args


def perform_action(turn):
    """The caller owns the locked space and both votes in the same transaction."""
    member, plan = turn.prompt.author, turn.plan
    tool, result = plan["tool"], plan["result"]
    if tool in chat_edits.EDIT_TOOLS:
        return chat_edits.apply_edit(member, tool, result)
    if tool in ("journal", "new_plan"):
        entry = Activity(id=uuid.uuid4(), space_id=member.space_id, author=member)
        set_activity_fields(member, entry, {
            "title": result["title"], "status": "journal" if tool == "journal" else "planned",
            "body": result["description"] if tool == "journal" else "",
            "date": result.get("date"), "time_note": result.get("time_note", ""),
            "source_id": turn.prompt_id,
        })
        entry.save(force_insert=True)
        return entry
    if tool == "exhibit":
        content = build_glb(result["parts"])
        key = uuid.uuid4()
        record(MuseumExhibit, member, {"id": key, "title": result["title"], "description": result["description"],
               "file_name": "memowe-exhibit.glb", "size": len(content), "sha256": hashlib.sha256(content).hexdigest()},
               binary={"content": content, "parts": result["parts"]})
        return MuseumExhibit.objects.get(pk=key)
    raise Problem("这张卡没有可执行的行动", 409)
