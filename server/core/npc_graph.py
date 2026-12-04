"""The couple's shared cast and objects. Only accepted chat-agent turns write graph changes."""
import hashlib
import json
import uuid

from django.db import transaction
from django.db.models import Prefetch

from .api import Problem
from .models import Member, NpcChatAttachment, NpcEntity, NpcNote, NpcRelation, Space
from .npc_media import describe


class Clarification(Problem):
    """The author can identify an endpoint or attachment in a follow-up message."""


def snapshot(space):
    media = NpcChatAttachment.objects.filter(message__space=space, message__withdrawn=False).only(
        "message_id", "kind", "name").order_by("message__seq")
    entities = space.npc_entities.prefetch_related(Prefetch("media", queryset=media, to_attr="visible_media"))
    return {
        "npc_entities": [{"id": str(row.pk), "kind": row.kind, "name": row.name, "bio": row.bio,
                          "media": [describe(item) for item in row.visible_media]}
                         for row in entities.order_by("kind", "name", "id")],
        "npc_relations": [{"id": str(row.id), "source_id": str(row.source_member_id or row.source_entity_id),
                           "target_id": str(row.target_member_id or row.target_entity_id), "label": row.label}
                          for row in space.npc_relations.order_by("id")],
    }


def available_id(space_id, kind, name, occupied):
    # Preserve every existing name-based activity link. A renamed card retains its id,
    # so a later person introduced under its old name needs a fresh identity.
    seed = name if kind == "person" else "object:" + name
    key = str(uuid.uuid5(space_id, seed))
    while key in occupied:
        key = str(uuid.uuid5(space_id, key))
    return key


def activity_person_ids(space, names):
    names = set(names)
    if not names:
        return {}
    known = dict(space.npc_entities.filter(kind="person", name__in=names).values_list("name", "pk"))
    if names - known.keys():
        occupied = {str(key) for key in space.npc_entities.values_list("pk", flat=True)}
        occupied.update(str(key) for key in space.members.values_list("pk", flat=True))
        rows = []
        for name in sorted(names - known.keys()):
            key = available_id(space.pk, "person", name, occupied)
            occupied.add(key)
            known[name] = key
            rows.append(NpcEntity(id=key, space=space, kind="person", name=name))
        NpcEntity.objects.bulk_create(rows)
    return {name: str(key) for name, key in known.items()}


def _fields(value, allowed):
    if not isinstance(value, dict) or set(value) - set(allowed):
        raise Problem("人物或物件资料的字段无效")


def _string(value, length, blank=False):
    if not isinstance(value, str):
        raise Problem("人物、物件或关系的文字无效")
    value = value.strip()
    if len(value) > length or (not value and not blank) or "\0" in value:
        raise Problem("人物、物件或关系的文字无效")
    try:
        value.encode("utf-8")
    except UnicodeEncodeError:
        raise Problem("人物、物件或关系的文字无效")
    return value


def _items(values, limit):
    if not isinstance(values, list) or len(values) > limit:
        raise Problem("本次人物、物件或关系的修改数量无效")
    return values


def _uuid(value):
    try:
        return str(uuid.UUID(str(value)))
    except (ValueError, AttributeError):
        raise Problem("资料编号无效")


def _option(value, options):
    if not isinstance(value, str) or value not in options:
        raise Problem("人物、物件或关系的类型无效")
    return value


def _referenced_activities(space, key):
    for entry in space.activities.filter(withdrawn=False).only("id", "people"):
        mentions = [person for person in entry.people if person["id"] == key]
        if mentions:
            yield entry, mentions


def _resolve_endpoint(value, nodes):
    _fields(value, ["kind", "id", "name"])
    kind = _option(value.get("kind"), ("member", "person", "object"))
    if "id" in value:
        row = nodes.get(_uuid(value["id"]))
        if not row or row["kind"] != kind or ("name" in value and row["name"] != value["name"]):
            raise Problem("关系端点不在当前空间或称呼已改变", 409)
    else:
        name = _string(value.get("name"), 80)
        matches = [row for row in nodes.values() if row["kind"] == kind and row["name"] == name]
        if len(matches) != 1:
            raise Clarification("这条关系的两端分别是谁？如果两位成员同名，可以说「我」或「我的伴侣」。")
        row = matches[0]
    return {k: row[k] for k in ("kind", "id", "name")}


def prepare(member, changes, allowed_media_ids=(), *, _revalidate=False):
    """Resolve model output against this space without writes. Return JSON-safe, versioned operations."""
    _fields(changes, ["entities", "relations", *(["version"] if _revalidate else [])])
    graph = snapshot(member.space)
    members = [{"id": str(key), "kind": "member", "name": name}
               for key, name in member.space.members.order_by("id").values_list("id", "name")]
    fingerprint = json.dumps([graph, members], ensure_ascii=False, sort_keys=True).encode()
    version = hashlib.sha256(fingerprint).hexdigest()
    if _revalidate and changes.get("version") != version:
        raise Problem("人物和物件的关系已更新，请按最新资料重试", 409)
    nodes = {row["id"]: row for row in [*graph["npc_entities"], *members]}
    names = {(row["kind"], row["name"]): row["id"] for row in graph["npc_entities"]}
    occupied = set(nodes)
    entity_ops, relation_ops = [], []
    touched, claimed_media = set(), set()
    allowed = {str(key) for key in allowed_media_ids}
    for item in _items(changes.get("entities", []), 40):
        _fields(item, ["kind", "id", "name", "new_name", "bio", "operation", "add_media_ids", "remove_media_ids"])
        kind = _option(item.get("kind"), ("person", "object"))
        operation = _option(item.get("operation", "upsert"), ("upsert", "remove"))
        name = _string(item["name"], 80) if "name" in item else None
        key = _uuid(item["id"]) if "id" in item else names.get((kind, name))
        row = nodes.get(key)
        if row and (row["kind"] != kind or (name is not None and name != row["name"])):
            raise Problem("人物或物件称呼已改变，请重新查看", 409)
        if row is None:
            if operation == "remove" or not name:
                raise Problem("这一资料不在当前空间", 404)
            new_id = available_id(member.space_id, kind, name, occupied)
            if key and (not _revalidate or key != new_id):
                raise Problem("这一资料不在当前空间", 404)
            key = new_id
            occupied.add(key)
        else:
            name = row["name"]
        if key in touched:
            raise Problem("同一份资料请合并到一次修改中")
        touched.add(key)
        op = {"id": key, "kind": kind, "name": name, "operation": operation}
        if operation == "remove":
            if set(item) - {"id", "kind", "name", "operation"}:
                raise Problem("移除资料时请单独指定要移除的人物或物件")
            if kind == "person" and next(_referenced_activities(member.space, key), None):
                raise Clarification(f"已有活动记下了「{name}」。想保留这段经历，只清除人物简介、附件或特定关系吗？")
            del nodes[key], names[kind, name]
        else:
            new_name = _string(item.get("new_name", name), 80)
            if names.get((kind, new_name), key) != key:
                raise Problem("已有相同称呼的人物或物件", 409)
            if new_name != name:
                op["new_name"] = new_name
            names.pop((kind, name), None)
            names[kind, new_name] = key
            nodes[key] = {"kind": kind, "name": new_name, "id": key}
            if "bio" in item:
                op["bio"] = _string(item["bio"], 1600, blank=True)
            for field in ("add_media_ids", "remove_media_ids"):
                if field in item:
                    op[field] = list(dict.fromkeys(_uuid(value) for value in _items(item[field], 20)))
            added, removed = set(op.get("add_media_ids", [])), set(op.get("remove_media_ids", []))
            if added - allowed:
                raise Clarification("请引用要收录的照片或模型，在聊天中告诉我放到哪位人物或哪个物件名下。")
            if added & removed:
                raise Problem("同一份附件不能同时添加和移除")
            if removed - {media["id"] for media in (row or {}).get("media", [])}:
                raise Problem("要移除的附件未关联到这份资料", 409)
            claimed_media.update(added)
        entity_ops.append(op)
    if claimed_media and NpcChatAttachment.objects.filter(
        pk__in=claimed_media, message__space_id=member.space_id, message__withdrawn=False
    ).count() != len(claimed_media):
        raise Problem("附件已撤回或不在这个空间", 409)
    seen_edges = set()
    for edge in _items(changes.get("relations", []), 100):
        _fields(edge, ["operation", "source", "target", "label"])
        operation = _option(edge.get("operation", "add"), ("add", "remove"))
        source, target = (_resolve_endpoint(edge.get(side), nodes) for side in ("source", "target"))
        label = _string(edge.get("label"), 80)
        signature = (source["id"], target["id"], label)
        if source["id"] == target["id"] or signature in seen_edges:
            raise Problem("关系的两端须不同，同一条关系请只修改一次")
        seen_edges.add(signature)
        relation_ops.append({"operation": operation, "source": source, "target": target, "label": label})
    if not entity_ops and not relation_ops:
        raise Problem("请指定需要维护的人物、物件或关系")
    return {"entities": entity_ops, "relations": relation_ops, "version": version}


@transaction.atomic
def apply(member, prepared, allowed_media_ids=()):
    """Serialize with activity, chat, and media writes. The caller publishes the turn's content revision."""
    space = Space.objects.select_for_update().filter(id=member.space_id, active=True).first()
    if space is None or not Member.objects.filter(pk=member.pk, space=space).exists():
        raise Problem("空间不可用", 409)
    plan = prepare(member, prepared, allowed_media_ids, _revalidate=True)
    from .api import art
    from .agent_turns import recheck_records

    changed_keys = set()
    for op in plan["entities"]:
        key = op["id"]
        if op["operation"] == "remove":
            space.npc_entities.filter(pk=key).delete()
            NpcNote.objects.filter(space=space, npc_id=key).update(visible=False)
            if op["kind"] == "person":
                art().invalidate(str(space.pk), "npc", key)
        else:
            name = op.get("new_name", op["name"])
            defaults = {"kind": op["kind"], "name": name, "managed": True}
            if "bio" in op:
                defaults["bio"] = op["bio"]
            entity, created = space.npc_entities.update_or_create(id=key, defaults=defaults)
            if op.get("add_media_ids"):
                entity.media.add(*op["add_media_ids"])
            if op.get("remove_media_ids"):
                entity.media.remove(*op["remove_media_ids"])
            if created and entity.kind == "person":
                art().enqueue_npc(str(space.pk), key)
            if entity.kind == "person" and name != op["name"]:
                for activity, mentions in _referenced_activities(space, key):
                    for person in mentions:
                        person["name"] = name
                    activity.save(update_fields=["people"])
                    from .agent_turns import activity_keys
                    changed_keys.update(activity_keys(activity))
                NpcNote.objects.filter(space=space, npc_id=key).update(npc_name=name)
        if op["kind"] == "person":
            changed_keys.add("person/" + key)
    for op in plan["relations"]:
        fields = {"space": space, "label": op["label"]}
        for side in ("source", "target"):
            endpoint = op[side]
            is_member = endpoint["kind"] == "member"
            fields[f"{side}_{'member' if is_member else 'entity'}_id"] = endpoint["id"]
            if not is_member and op["operation"] == "add":
                space.npc_entities.filter(pk=endpoint["id"], managed=False).update(managed=True)
        if op["operation"] == "add":
            NpcRelation.objects.get_or_create(**fields)
        else:
            NpcRelation.objects.filter(**fields).delete()
    if changed_keys:
        recheck_records(space, changed_keys)
    return snapshot(space)
