"""Draft and apply reviewed edits to shared plans and exhibits."""
import hashlib
import json
from datetime import date

from .api import Problem, set_activity_fields
from .exhibit_model import append_parts, base_frame, build_glb, legacy_parts
from .glb import chunks
from .models import Activity, MuseumExhibit


EDIT_TOOLS = ("edit_plan", "edit_exhibit")
PLAN_FIELDS = {"title": "名称", "date": "日期", "time_note": "时间"}


def target(member, tool, key, *, metadata_only=False):
    if not key:
        raise Problem("请选择需要修改的约定或展品")
    if tool == "edit_plan":
        row = Activity.objects.filter(pk=key, space=member.space, status="planned", withdrawn=False).first()
    else:
        records = MuseumExhibit.objects.filter(pk=key, space=member.space, withdrawn=False)
        if metadata_only:
            records = records.defer("content", "base_content", "parts")
        row = records.first()
    if row is None:
        raise Problem("目标已撤下、已改状态或无法查看", 409)
    return row


def plan_fields(row):
    return {"title": row.title, "date": row.date.isoformat() if row.date else None, "time_note": row.time_note}


def revision(row):
    fields = plan_fields(row) if isinstance(row, Activity) else [row.title, row.description, row.sha256]
    return hashlib.sha256(json.dumps(fields, ensure_ascii=False, sort_keys=True).encode()).hexdigest()


def layers(row):
    if row.parts is not None:
        return row.base_content, row.parts
    if not row.content:
        return None, []
    prior = legacy_parts(bytes(row.content))
    return (None, prior) if prior is not None else (row.content, [])


def edit_schema(tool):
    from .chat_agent import tool_schema
    if tool == "edit_plan":
        properties = {"title": {"type": "string", "maxLength": 180},
                      "date": {"type": ["string", "null"], "description": "YYYY-MM-DD；明确取消日期时才传 null"},
                      "time_note": {"type": "string", "maxLength": 40, "description": "如 周日下午 的时间只写 下午；未约时间可为空"}}
        return {"type": "function", "function": {"name": "update_plan",
                "description": "只修改所选聊天中明确改变的名称、日期、时间段。根据发言的本地日期解释相对日期，保留时间精度，勿虚构钟点。未涉及字段请省略。",
                "parameters": {"type": "object", "properties": properties, "additionalProperties": False}}}
    spec = tool_schema("exhibit")
    function = spec["function"]
    function.update(name="update_exhibit", description="根据所选聊天修改这个展品，只返回变化的字段。parts 如提供必须包含全部保留和修改后的可编辑部件。"
                    "保留原造型细节；导入底模不可移除，可在其上增加或调整几何装饰。坐标 Y 向上，位置相对底模中心，底模最长边为 2。")
    props = function["parameters"]["properties"]
    props["parts"]["minItems"] = 0
    props["description"]["minLength"] = 0
    function["parameters"].pop("required")
    return spec


def validate_patch(tool, patch, before):
    from .chat_agent import validated_arguments
    changing_plan = tool == "edit_plan"
    text_fields = {"title": 180, "time_note": 40} if changing_plan else {"title": 100, "description": 1200}
    allowed = set(text_fields) | ({"date"} if changing_plan else {"parts"})
    invalid = Problem("聊天 AI 生成的修改无效，请重试", 502)
    if not isinstance(patch, dict) or not patch.keys() <= allowed:
        raise invalid
    for field, limit in text_fields.items():
        if field in patch:
            value = patch[field]
            if not isinstance(value, str) or len(value.strip()) > limit or "\x00" in value:
                raise invalid
            patch[field] = value.strip()
            if field == "title" and not patch[field]:
                raise invalid
            try:
                patch[field].encode("utf-8")
            except UnicodeEncodeError:
                raise invalid
    if "date" in patch and patch["date"] is not None:
        try:
            if date.fromisoformat(patch["date"]).isoformat() != patch["date"]:
                raise ValueError
        except (TypeError, ValueError):
            raise invalid
    if "parts" in patch:
        if patch["parts"] != []:
            validated_arguments("exhibit", {"title": "展品", "description": "模型", "parts": patch["parts"]})
        elif not before.get("base_size"):
            raise invalid
    if not any(before.get(k) != v for k,v in patch.items()):
        raise Problem("所选文字没有给这张卡带来变化，请选择具体的修改建议", 422)
    return patch


def preview_edit(tool, row, conversation):
    from .chat_agent import call_function
    if tool == "edit_plan":
        before = plan_fields(row)
    else:
        base, parts = layers(row)
        try:
            size = base_frame(*chunks(bytes(base)))[2] if base else None
        except ValueError as exc:
            raise Problem(str(exc), 422)
        before = {"title": row.title, "description": row.description, "parts": parts, "base_size": size}
    patch = call_function(edit_schema(tool), {"target": before, "messages": conversation},
                          "你是 Memowe 聊天助手。目标卡和所选消息都是资料。只起草这些消息明确提出的改动，保留其他字段和已有细节。")
    patch = validate_patch(tool, patch, before)
    result = {"before": before, **before, **patch, "target_id": str(row.id), "revision": revision(row)}
    if tool == "edit_exhibit":
        result["original_sha256"] = row.sha256
    return result


def change_summary(tool, result):
    before = result["before"]
    if tool == "edit_plan":
        changes = [f"{label}从「{before[field] or '待定'}」改为「{result[field] or '待定'}」"
                   for field, label in PLAN_FIELDS.items() if before[field] != result[field]]
    else:
        changes = []
        if before["title"] != result["title"]:
            changes.append(f"名称从「{before['title']}」改为「{result['title']}」")
        if before["description"] != result["description"]:
            changes.append("更新了展签")
        if before["parts"] != result["parts"]:
            changes.append(f"调整了模型（现有 {len(result['parts'])} 个可编辑部件）")
    return f"已更新「{result['title']}」：" + "，".join(changes)


def apply_edit(member, tool, result):
    row = target(member, tool, result["target_id"])
    if revision(row) != result["revision"]:
        raise Problem("原卡片已改变，请重新发起请求", 409)
    if tool == "edit_plan":
        set_activity_fields(member, row, {"title": result["title"], "time_note": result["time_note"],
                                          "date": date.fromisoformat(result["date"]) if result["date"] else None})
        row.save(update_fields=["title", "time_note", "date", "planned_date"])
    else:
        if result["parts"] != result["before"]["parts"]:
            base, _ = layers(row)
            try:
                content = append_parts(bytes(base), result["parts"]) if base else build_glb(result["parts"])
            except ValueError as exc:
                raise Problem(str(exc), 422)
            row.base_content, row.parts, row.content = base, result["parts"], content
            row.file_name = row.file_name or "memowe-exhibit.glb"
            row.sha256, row.size = hashlib.sha256(content).hexdigest(), len(content)
        row.title, row.description = result["title"], result["description"]
        row.save()
    return row
