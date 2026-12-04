import hashlib
import json
import math
import secrets
import hmac
import uuid
from contextlib import nullcontext
from functools import wraps

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from django.db import IntegrityError, transaction
from django.http import JsonResponse
from django.core.serializers.json import DjangoJSONEncoder
from django.db.models import F
from django.utils import timezone
from django.views.decorators.csrf import csrf_exempt
from rest_framework import serializers

from . import world
from .models import Activity, Contribution, EarnedDay, MapLocation, Member, Message, NpcNote, Redemption, Space, Visit


class Unchanged(dict):
    """A successful replay returned without a new shared state revision."""


class Problem(Exception):
    def __init__(self, message, status=400):
        self.message = message
        self.status = status


def digest(token):
    return hashlib.sha256(token.encode()).hexdigest()


def room_group(space_id):
    return f"space.{space_id}"


def notify(space_id, disconnected=False):
    event = {"type": "room.close" if disconnected else "room.changed"}
    transaction.on_commit(lambda: async_to_sync(get_channel_layer().group_send)(room_group(space_id), event))


def member_for_token(header):
    scheme, _, token = header.partition(" ")
    if scheme.lower() != "bearer" or not token or len(token) > 256:
        return None
    return Member.objects.filter(token_hash=digest(token), space__active=True).select_related("space").first()


def endpoint(methods, authenticate=True, broadcast=True, versioned=False, read_only=False):
    def decorator(view):
        @csrf_exempt
        @wraps(view)
        def wrapped(request, *args, **kwargs):
            try:
                if request.method not in methods.split():
                    raise Problem("不支持这个请求方式", 405)
                mutates = request.method != "GET" and not read_only
                with nullcontext() if read_only else transaction.atomic():
                    member = None
                    if authenticate:
                        member = member_for_token(request.headers.get("Authorization", ""))
                        if member is None:
                            raise Problem("请重新连接你们的空间", 401)
                        if mutates:
                            locked = Space.objects.select_for_update().filter(pk=member.space_id, active=True).first()
                            if locked is None:
                                raise Problem("这个空间已断开", 401)
                            if not Member.objects.filter(pk=member.id, token_hash=member.token_hash).exists():
                                raise Problem("设备凭据已更新", 401)
                            member.space = locked
                    result = view(request, member, *args, **kwargs)
                    if member and broadcast and mutates and not isinstance(result, Unchanged):
                        if versioned or view.__module__ == __name__:
                            Space.objects.filter(pk=member.space_id).update(content_version=F("content_version") + 1)
                        notify(member.space_id)
                    response = JsonResponse(result) if isinstance(result, dict) else result
                    response["Cache-Control"] = "private, no-store"
                    return response
            except Problem as exc:
                return JsonResponse({"error": exc.message}, status=exc.status)
            except IntegrityError:
                # Another request can claim the same client-generated UUID in a different space.
                return JsonResponse({"error": "记录编号或关联发生冲突"}, status=409)
        return wrapped
    return decorator


def payload(request):
    if request.content_type != "application/json":
        raise Problem("请发送 JSON", 415)
    try:
        data = json.loads(request.body)
    except (ValueError, UnicodeError):
        raise Problem("JSON 格式错误")
    if not isinstance(data, dict):
        raise Problem("需要一个 JSON 对象")
    return data


def parsed(schema, request, partial=False):
    values = schema(data=payload(request), partial=partial)
    if not values.is_valid():
        field, errors = next(iter(values.errors.items()))
        raise Problem(f"{field}: {errors[0] if isinstance(errors, list) else errors}")
    return values.validated_data


class AccountInput(serializers.Serializer):
    name = serializers.CharField(max_length=50)


class JoinInput(AccountInput):
    invite = serializers.CharField(max_length=32)


class Identified(serializers.Serializer):
    id = serializers.UUIDField()


class MessageInput(Identified):
    utc_offset_minutes = serializers.IntegerField(default=0, min_value=-840, max_value=840)
    memory_source_key = serializers.CharField(max_length=64, required=False)
    place_invite_id = serializers.UUIDField(required=False, allow_null=True)
    exhibit_id = serializers.UUIDField(required=False, allow_null=True)
    sticker_id = serializers.CharField(max_length=36, required=False)
    reply_id = serializers.UUIDField(required=False, allow_null=True)
    text = serializers.CharField(max_length=12000, required=False, allow_blank=True, default="")
    activity_id = serializers.UUIDField(required=False, allow_null=True)
    asset_id = serializers.UUIDField(required=False, allow_null=True)


class PersonInput(serializers.Serializer):
    name = serializers.CharField(max_length=80)
    role = serializers.CharField(max_length=64, required=False, allow_blank=True, default="")


class CoordinateField(serializers.FloatField):
    def to_internal_value(self, data):
        value = super().to_internal_value(data)
        if isinstance(data, bool) or not math.isfinite(value):
            self.fail("invalid")
        return value


class StopLabel(serializers.Serializer):
    place = serializers.CharField(max_length=160)


class StopInput(StopLabel):
    location_id = serializers.UUIDField(required=False)
    latitude = CoordinateField(min_value=-90, max_value=90, required=False)
    longitude = CoordinateField(min_value=-180, max_value=180, required=False)
    kind = serializers.ChoiceField(choices=MapLocation.Kind.values, required=False)


class ActivityInput(Identified):
    title = serializers.CharField(max_length=180)
    body = serializers.CharField(max_length=40000, required=False, allow_blank=True, trim_whitespace=False)
    visibility = serializers.ChoiceField(choices=["shared"], required=False)
    time_note = serializers.CharField(max_length=40, allow_blank=True, required=False)
    date = serializers.DateField(required=False, allow_null=True, default=None)
    status = serializers.ChoiceField(choices=["planned", "done", "cancelled", "journal"])
    places = serializers.ListField(child=serializers.CharField(max_length=160), max_length=32, required=False, default=list)
    people = PersonInput(many=True, required=False, default=list)
    location_pins = StopInput(many=True, required=False, max_length=32)
    source_id = serializers.UUIDField(required=False, allow_null=True)
    parent_id = serializers.UUIDField(required=False, allow_null=True)


class ContributionInput(Identified):
    text = serializers.CharField(max_length=12000, required=False, allow_blank=True, default="")
    asset_id = serializers.UUIDField(required=False, allow_null=True)


class RedemptionInput(Identified):
    item = serializers.ChoiceField(choices=["wood_frame", "double_frame"])


class VisitInput(serializers.Serializer):
    place = serializers.CharField(max_length=160)


def art():
    from artmedia import services
    return services


def new_member(space, name, slot):
    token = secrets.token_urlsafe(36)
    recovery = secrets.token_urlsafe(24)
    member = Member.objects.create(space=space, name=name, token_hash=digest(token), recovery_hash=digest(recovery), slot=slot)
    return member, token, recovery


@endpoint("POST", authenticate=False)
def spaces(request, _):
    data = parsed(AccountInput, request)
    invite = secrets.token_hex(6).upper()
    space = Space.objects.create(invite=invite)
    _, token, recovery = new_member(space, data["name"], 1)
    return {"token": token, "invite": invite, "recovery": recovery}


@endpoint("POST", authenticate=False)
def join(request, _):
    data = parsed(JoinInput, request)
    space = Space.objects.select_for_update().filter(invite=data["invite"].upper(), active=True).first()
    if not space:
        raise Problem("邀请码无效或已经使用", 404)
    _, token, recovery = new_member(space, data["name"], 2)
    space.invite = None
    space.save(update_fields=["invite"])
    art().enqueue_pair(str(space.id), [str(x) for x in space.members.order_by("slot").values_list("id", flat=True)])
    notify(space.id)
    return {"token": token, "recovery": recovery}


def get_activity(member, activity_id, owner=False):
    activity = Activity.objects.filter(pk=activity_id, space=member.space, withdrawn=False).first()
    if not activity:
        raise Problem("活动不存在", 404)
    if owner and activity.author_id != member.id:
        raise Problem("仅发起人可修改活动", 403)
    return activity


def existing(model, key, owner_id, space_id):
    # A retry cannot recreate a withdrawn entry or take over somebody else's UUID.
    obj = model.objects.filter(id=key).first()
    if obj:
        target_space = obj.activity.space_id if model == Contribution else obj.space_id
        if target_space != space_id or obj.author_id != owner_id:
            raise Problem("记录编号已使用", 409)
    return obj


def validate_asset(member, asset_id, *, include_files=False):
    if asset_id and not art().owns_asset(str(member.space_id), str(asset_id), str(member.id), include_files=include_files):
        raise Problem("附件不可用", 404)


@endpoint("POST")
def messages(request, member):
    from . import npc_media
    from .models import NpcChatAttachment
    model = None
    if request.content_type == "multipart/form-data":
        data, model = npc_media.parse_model_message(request)
    else:
        data = parsed(MessageInput, request)
    offset = data.pop("utc_offset_minutes")
    place_id = data.get("place_invite_id")
    previous = existing(Message, data["id"], member.id, member.space_id)
    if previous:
        if not previous.withdrawn:
            if previous.asset_id != data.get("asset_id"):
                raise Problem("这个消息编号已用于其他附件", 409)
            attached = NpcChatAttachment.objects.filter(message=previous, kind="model").values("digest").first()
            if (model is not None) != (attached is not None) or (model and attached["digest"] != model["digest"]):
                raise Problem("这个消息编号已用于其他附件", 409)
        if not previous.withdrawn and (previous.place_invite_id != place_id or
                                       (place_id and (previous.text != data["text"] or previous.reply_id != data.get("reply_id")))):
            raise Problem("这个消息编号已用于其他内容", 409)
        return Unchanged()
    if place_id:
        if any(data.get(key) for key in ("asset_id", "activity_id", "exhibit_id", "sticker_id", "memory_source_key")):
            raise Problem("地标邀请只能附带文字")
        if not world.unlocked_locations(member.space).filter(pk=place_id).exists():
            raise Problem("这个共同地标未解锁或已移除", 404)
        if member.space.members.count() != 2:
            raise Problem("伴侣加入星球后才能发送邀请", 409)
    activity_id, asset_id = data.get("activity_id"), data.get("asset_id")
    exhibit_id = data.get("exhibit_id")
    source_key = data.get("memory_source_key")
    if source_key:
        from .memory_search import linked_titles
        shared = member.space.activities.filter(withdrawn=False).only("places", "people")
        if source_key not in linked_titles(member.space, shared):
            raise Problem("来源已移除或无法查看", 404)
    if exhibit_id:
        from .models import MuseumExhibit
        if not MuseumExhibit.objects.filter(id=exhibit_id, space=member.space, withdrawn=False).exists():
            raise Problem("展品不存在或已撤下", 404)
    if not (model or activity_id or asset_id or data["text"] or data.get("sticker_id") or exhibit_id or place_id or source_key):
        raise Problem("消息内容为空")
    if "sticker_id" in data:
        from .stickers import validate_sticker
        data["sticker_id"] = validate_sticker(member.space, data["sticker_id"])
    if activity_id:
        get_activity(member, activity_id)
    if data.get("reply_id") and not Message.objects.filter(id=data["reply_id"], space=member.space, withdrawn=False).exists():
        raise Problem("被回复的消息不存在", 404)
    validate_asset(member, asset_id, include_files=True)
    message = Message.objects.create(author=member, space=member.space, **data)
    if model:
        NpcChatAttachment.objects.create(message=message, **model)
    elif asset_id:
        npc_media.link_chat_photo(message)
    from .push import queue_message
    from .agent_turns import enqueue
    enqueue(message, offset)
    queue_message(message)
    return {}


def wallet(space, member=None):
    from .venues import shared_growth
    owned = list(space.redemptions.order_by("item").values_list("item", flat=True))
    balances = {str(key): coins for key, coins in space.members.values_list("id", "coins")}
    data = {"growth": shared_growth(space), "decorations": owned, "balances": balances}
    if member is not None:
        data["coins"] = balances[str(member.id)]
    return data


def settle(activity):
    if activity.status != "done":
        return
    if not activity.reward_considered:
        _, earned = EarnedDay.objects.get_or_create(space=activity.space, date=activity.actual_date)
        if earned:
            Member.objects.filter(pk=activity.author_id).update(coins=F("coins") + 1)
        activity.reward_considered = True
        activity.save(update_fields=["reward_considered"])
    contributors = activity.contributions.filter(withdrawn=False).values("author_id").distinct().count()
    if contributors == 2:
        if not activity.co_created:
            activity.co_created = True
            activity.save(update_fields=["co_created"])
        category = art().safe_topic(activity.title)
        art().enqueue_creation(str(activity.space_id), str(activity.id), category)


def set_activity_fields(member, activity, data):
    from . import milestones
    before = None if activity._state.adding else milestones.source(activity)
    if "source_id" in data and data["source_id"] is not None:
        if not Message.objects.filter(id=data["source_id"], space=member.space, withdrawn=False).exists():
            raise Problem("来源消息不可用", 404)
    if "parent_id" in data and data["parent_id"] is not None:
        if data["parent_id"] == activity.id:
            raise Problem("活动不能引用自身")
        get_activity(member, data["parent_id"])
    if len(data.get("people", [])) > 50:
        raise Problem("关联人物过多")
    if "people" in data:
        from .npc_graph import activity_person_ids

        ids = activity_person_ids(member.space, [person["name"] for person in data["people"] if person.get("name")])
        records = []
        seen = set()
        for person in data["people"]:
            if not person.get("name"):
                raise Problem("请填写人物姓名")
            key = (person["name"], person.get("role", ""))
            if key in seen:
                continue
            seen.add(key)
            records.append({"name": key[0], "role": key[1], "id": ids[key[0]]})
        data["people"] = records
    if "places" in data:
        data["places"] = list(dict.fromkeys(data["places"]))
    for field in ("title", "body", "date", "time_note", "status", "places", "people", "source_id", "parent_id"):
        if field in data:
            setattr(activity, field, data[field])
    if activity.status == "done":
        if activity.date is None:
            raise Problem("已发生的活动需要实际日期")
        activity.actual_date = activity.date
    else:
        activity.actual_date = None
        if activity.status == "planned":
            activity.planned_date = activity.date
    if before is not None and before != milestones.source(activity):
        milestones.retire(activity.milestones.filter(withdrawn=False))


def sync_npcs(space, before, after):
    old, new = {p["id"] for p in before}, {p["id"] for p in after}
    for key in new - old:
        art().enqueue_npc(str(space.id), key)
    if old - new:
        remaining = {p["id"] for people in space.activities.filter(withdrawn=False).values_list("people", flat=True) for p in people}
        absent = old - new - remaining
        retained = space.npc_entities.filter(pk__in=absent, managed=True).values_list("pk", flat=True)
        absent -= {str(key) for key in retained}
        space.npc_entities.filter(pk__in=absent, managed=False).delete()
        world.detach_npc_notes(space, absent)
        for key in absent:
            art().invalidate(str(space.id), "npc", key)
    if old != new:
        from .agent_turns import recheck_records
        recheck_records(space, {"npc-graph"})


@endpoint("POST")
def activities(request, member):
    data = parsed(ActivityInput, request)
    if existing(Activity, data["id"], member.id, member.space_id):
        return {}
    entry = Activity(id=data["id"], space=member.space, author=member)
    set_activity_fields(member, entry, data)
    entry.save(force_insert=True)
    apply_pins(member, entry, data.get("location_pins", []))
    sync_npcs(member.space, [], entry.people)
    settle(entry)
    return {}


@endpoint("PATCH DELETE")
def activity_detail(request, member, activity_id):
    from . import milestones
    from .agent_turns import activity_keys, recheck_records
    activity = get_activity(member, activity_id, owner=request.method == "DELETE")
    affected_keys = activity_keys(activity)
    prior_people = activity.people
    prior_status = activity.status
    if request.method == "DELETE":
        milestones.retire(activity.milestones.filter(withdrawn=False))
        activity.withdrawn = True
        activity.save(update_fields=["withdrawn"])
        Message.objects.filter(activity=activity, is_edit_notice=True).update(text="", withdrawn=True)
        art().invalidate(str(member.space_id), "scene", str(activity.id))
        sync_npcs(member.space, prior_people, [])
        world.unlink_stops(activity, activity.location_links.all())
        recheck_records(member.space, affected_keys)
        return {}
    data = parsed(ActivityInput, request, partial=True)
    if "id" in data and data["id"] != activity.id:
        raise Problem("活动编号不能更改")
    if "parent_id" in data and data["parent_id"] != activity.parent_id:
        raise Problem("不能修改重访来源")
    set_activity_fields(member, activity, data)
    activity.save()
    apply_pins(member, activity, data.get("location_pins", []))
    removed_links = activity.location_links.all()
    if activity.status != "cancelled":
        removed_links = removed_links.exclude(label__in=activity.places)
    world.unlink_stops(activity, removed_links)
    activity.visits.exclude(place__in=activity.places).delete()
    if activity.status != "done":
        activity.visits.all().delete()
    sync_npcs(member.space, prior_people, activity.people)
    if activity.status != "done" and activity.co_created:
        art().invalidate(str(member.space_id), "scene", str(activity.id))
    settle(activity)
    if prior_status == "planned" and activity.status == "done":
        from .memory_cards import after_outing
        after_outing(member, activity)
    recheck_records(member.space, affected_keys | activity_keys(activity))
    return {}


@endpoint("POST")
def contributions(request, member, activity_id):
    activity = get_activity(member, activity_id)
    data = parsed(ContributionInput, request)
    previous = existing(Contribution, data["id"], member.id, member.space_id)
    if previous:
        if previous.activity_id != activity_id:
            raise Problem("回应编号已使用", 409)
        return {}
    if not (data["text"] or data.get("asset_id")):
        raise Problem("回应内容为空")
    validate_asset(member, data.get("asset_id"))
    Contribution.objects.create(activity=activity, author=member, **data)
    settle(activity)
    return {}


@endpoint("POST DELETE")
def visits(request, member, activity_id):
    activity = get_activity(member, activity_id)
    data = parsed(VisitInput, request)
    if activity.status != "done" or data["place"] not in activity.places:
        raise Problem("请选择已发生的活动地点")
    args = {"activity": activity, "member": member, "place": data["place"]}
    if request.method == "DELETE":
        Visit.objects.filter(**args).delete()
    else:
        Visit.objects.get_or_create(**args)
    return {}


@endpoint("POST")
def redeem(request, member):
    data = parsed(RedemptionInput, request)
    prior = Redemption.objects.filter(pk=data["id"]).first()
    if prior:
        if prior.space_id != member.space_id or prior.item != data["item"]:
            raise Problem("兑换编号已使用", 409)
        return {}
    current = wallet(member.space, member)
    if data["item"] in current["decorations"]:
        return {}
    if current["coins"] < 3:
        raise Problem("还需要攒够 3 枚游戏币", 409)
    Member.objects.filter(pk=member.id).update(coins=F("coins") - 3)
    Redemption.objects.create(space=member.space, **data)
    return {}


@endpoint("POST", broadcast=False)
def disconnect(request, member):
    member.space.active = False
    member.space.invite = None
    member.space.save(update_fields=["active", "invite"])
    from .models import Device
    Device.objects.filter(member__space=member.space).delete()
    art().revoke_workspace(str(member.space_id))
    notify(member.space_id, disconnected=True)
    return {}


class RecoveryInput(serializers.Serializer):
    recovery = serializers.CharField(max_length=128)


@endpoint("POST", authenticate=False)
def recover(request, _):
    code_hash = digest(parsed(RecoveryInput, request)["recovery"])
    member = Member.objects.filter(recovery_hash=code_hash, space__active=True).first()
    if not member:
        raise Problem("恢复码无效或空间已解绑", 404)
    if not Space.objects.select_for_update().filter(id=member.space_id, active=True).exists():
        raise Problem("恢复码无效或空间已解绑", 404)
    token, recovery = secrets.token_urlsafe(36), secrets.token_urlsafe(24)
    if not Member.objects.filter(id=member.id, recovery_hash=code_hash).update(
        token_hash=digest(token), recovery_hash=digest(recovery)
    ):
        raise Problem("恢复码已被使用", 409)
    member.devices.all().delete()
    Space.objects.filter(pk=member.space_id).update(content_version=F("content_version") + 1)
    notify(member.space_id)
    return {"token": token, "recovery": recovery}


class MessageEdit(serializers.Serializer):
    text = serializers.CharField(max_length=12000)
    expected_edit_version = serializers.IntegerField(min_value=0)
    utc_offset_minutes = serializers.IntegerField(default=0, min_value=-840, max_value=840)


def editable_message(entry, member, is_memory_card):
    return (entry.author_id == member.id and not entry.withdrawn and not is_memory_card and
            not any((entry.is_edit_notice, entry.activity_id, entry.exhibit_id, entry.place_invite_id,
                     entry.sticker_id, entry.memory_source_key)))


@endpoint("PATCH DELETE")
def message_detail(request, member, message_id):
    entry = Message.objects.filter(id=message_id, space=member.space).first()
    if not entry:
        raise Problem("消息不存在", 404)
    if entry.author_id != member.id:
        raise Problem("只能修改或撤回自己的消息", 403)
    if request.method == "PATCH":
        from .agent_turns import respond_to_edit
        if not editable_message(entry, member, hasattr(entry, "memory_card")):
            raise Problem("这条消息已撤回或无法编辑", 409)
        edit = parsed(MessageEdit, request)
        if entry.text == edit["text"]:
            return Unchanged(edit_version=entry.edit_version)
        if edit["expected_edit_version"] != entry.edit_version:
            raise Problem("这条消息已经更新，请重新打开编辑", 409)
        entry.text = edit["text"]
        entry.edit_version += 1
        entry.edited_at = timezone.now()
        entry.save(update_fields=["text", "edit_version", "edited_at"])
        respond_to_edit(entry, edit["utc_offset_minutes"])
        return {"edit_version": entry.edit_version}
    entry.text, entry.asset_id, entry.reply_id, entry.activity_id, entry.withdrawn = "", None, None, None, True
    entry.sticker_id = ""
    entry.exhibit_id = None
    entry.memory_source_key = ""
    entry.place_invite_id = None
    entry.reactions.all().delete()
    from .models import NpcChatAttachment
    removed_media, _ = NpcChatAttachment.objects.filter(message=entry).delete()
    entry.save(update_fields=["text", "asset_id", "reply", "activity", "exhibit", "place_invite_id", "withdrawn", "sticker_id", "memory_source_key"])
    entry.collections.update(source=None)
    from .agent_turns import withdraw_source, recheck_records
    withdraw_source(entry)
    if removed_media:
        recheck_records(member.space, {"npc-graph"})
    return {}


@endpoint("DELETE")
def contribution_detail(request, member, activity_id, contribution_id):
    activity = get_activity(member, activity_id)
    entry = activity.contributions.filter(pk=contribution_id).first()
    if not entry:
        raise Problem("回应不存在", 404)
    if entry.author_id != member.id:
        raise Problem("只能撤回自己的回应", 403)
    if entry.withdrawn:
        return Unchanged()
    withdraw_contribution(activity, entry)
    return {}


def withdraw_contribution(activity, entry):
    entry.withdrawn, entry.asset_id, entry.text = True, None, ""
    entry.save(update_fields=["withdrawn", "asset_id", "text"])
    from .agent_turns import recheck_records
    keys = {f"activity/{activity.id}"}
    if entry.memory_card_id:
        keys.add(f"card/{entry.memory_card_id}")
    recheck_records(activity.space, keys)
    if activity.co_created and not activity.withdrawn:
        art().invalidate(str(activity.space_id), "scene", str(activity.id))
        settle(activity)


@endpoint("GET POST", broadcast=False)
def upload(request, member):
    from artmedia import views
    if request.method == "GET":
        return views.library(request, str(member.space_id), str(member.id))
    return views.upload(request, str(member.space_id), str(member.id))


@endpoint("GET DELETE")
def download(request, member, asset_id):
    from artmedia import views
    from artmedia.models import ArtTask, Asset

    asset = Asset.objects.filter(pk=asset_id, workspace_id=member.space_id).first()
    if not asset:
        raise Problem("附件不存在", 404)
    own = asset.source in {"upload", "original"} and asset.author_id == str(member.id)
    if request.method == "DELETE":
        if not own:
            raise Problem("只能删除自己的附件", 403)
        affected = Contribution.objects.filter(activity__space=member.space, asset_id=asset_id)
        activity_ids = set(affected.values_list("activity_id", flat=True))
        affected.filter(text="").update(withdrawn=True)
        affected.update(asset_id=None)
        attached = Message.objects.filter(space=member.space, asset_id=asset_id)
        attached.filter(text="", activity__isnull=True, exhibit__isnull=True, sticker_id="", memory_source_key="").update(withdrawn=True)
        Message.objects.filter(space=member.space, withdrawn=True, asset_id=asset_id).update(reply=None)
        Activity.objects.filter(space=member.space, source__withdrawn=True).update(source=None)
        attached.update(asset_id=None)
        from artmedia.storage import remove_assets
        keys = [asset.pk]
        if asset.original_id:
            keys.append(asset.original_id)
        remove_assets(Asset.objects.filter(pk__in=keys, workspace_id=member.space_id, author_id=str(member.id)))
        if asset.kind == "photo":
            from .agent_turns import recheck_records
            recheck_records(member.space, {"npc-graph"})
        for entry in member.space.activities.filter(pk__in=activity_ids, withdrawn=False):
            art().invalidate(str(member.space_id), "scene", str(entry.id))
            settle(entry)
        return {}
    if not own:
        if asset.visibility != "shared":
            raise Problem("附件不存在", 404)
        shared = Message.objects.filter(space=member.space, withdrawn=False, asset_id=asset_id).exists()
        if not shared and asset.kind != "file":
            shared = (member.space.stickers.filter(asset_id=asset_id).exists()
                      or Contribution.objects.filter(activity__space=member.space, activity__withdrawn=False,
                                                     withdrawn=False, asset_id=asset_id).exists()
                      or ArtTask.objects.filter(workspace_id=member.space_id, active=True, result_id=asset_id).exists())
        if not shared:
            raise Problem("附件不存在", 404)
    return views.download(request, str(member.space_id), asset_id)


def member_data(member):
    return {"id": member.id, "name": member.name}


def activity_data(entry, milestone=None):
    return {
        "id": entry.id, "author_id": entry.author_id, "title": entry.title, "date": entry.date, "time_note": entry.time_note,
        "status": entry.status, "body": entry.body, "visibility": "shared", "places": entry.places, "people": entry.people,
        "locations": {link.label: link.location_id for link in entry.location_links.all()},
        "source_id": entry.source_id, "parent_id": entry.parent_id,
        "actual_date": entry.actual_date, "planned_date": entry.planned_date,
        "milestone": milestone,
        "contributions": [
            {"id": c.id, "author_id": c.author_id, "text": c.text, "asset_id": c.asset_id,
             **({"from_memory_card": True} if c.memory_card_id else {})}
            for c in entry.contributions.all() if not c.withdrawn
        ],
        "visits": [{"place": visit.place, "member_id": visit.member_id} for visit in entry.visits.all()],
    }


@endpoint("GET")
def state(request, member):
    from .milestones import for_space as milestones_for_space
    from .npc_graph import snapshot as npc_snapshot
    from .reactions import reactions_by_message
    from .stickers import library
    from artmedia.palette import resident_palettes
    from .exports import requests_for
    from .venues import venue_state
    from . import pairroom
    tea_day = pairroom.today()
    artwork = art().list_art(str(member.space_id))
    palettes = resident_palettes(member.space_id, artwork)
    members = [{**member_data(x), "outfit_palette": palettes.get(str(x.id), [])}
               for x in member.space.members.order_by("slot")]
    export_requests = requests_for(member.space)
    # Core mutations advance the revision in the same transaction; art workers and expiring
    # export consent have separate lifecycles. Neither fingerprint query reads chat history.
    fingerprint = ["npc-graph-v1", "milestones-v1", tea_day.isoformat(), str(member.id), member.space.content_version,
                   member.space.invite, member.space.agent_name, members, artwork, export_requests]
    version = hashlib.sha256(json.dumps(fingerprint, cls=DjangoJSONEncoder, sort_keys=True,
                                        separators=(",", ":")).encode()).hexdigest()
    since = request.GET.get("since", "")
    if len(since) == 64 and since.isascii() and hmac.compare_digest(since, version):
        return {"unchanged": True, "version": version}
    activities = member.space.activities.filter(withdrawn=False).prefetch_related("contributions", "visits", world.activity_links()).order_by("created_at", "id")
    milestones = milestones_for_space(member.space)
    from .memory_cards import snapshots as memory_snapshots
    from .memory_search import linked_titles
    titles = linked_titles(member.space, activities)
    cards = memory_snapshots(member)
    from .agent_turns import snapshots as agent_snapshots
    agents = agent_snapshots(member.space)
    reactions = reactions_by_message(member.space)
    from .npc_media import metadata_for_messages
    npc_media = metadata_for_messages(member.space)
    from artmedia.models import Asset
    live_assets = member.space.messages.filter(withdrawn=False, asset_id__isnull=False).values("asset_id")
    files = {
        row.pk: {"id": row.pk, "name": row.original_name, "size": row.size, "mime_type": row.mime_type}
        for row in Asset.objects.filter(workspace_id=member.space_id, kind="file", pk__in=live_assets)
        .only("id", "original_name", "size", "mime_type")
    }
    return {
        "me": next(m for m in members if m["id"] == member.id), "members": members, "version": version,
        "agent_name": member.space.agent_name,
        "invite": member.space.invite, "stickers": library(member.space),
        "messages": [
            {"id": m.id, "seq": m.seq, "author_id": m.author_id, "text": m.text,
             "edit_version": m.edit_version, "edited_at": m.edited_at,
             **({"npc_media": npc_media[str(m.id)]} if str(m.id) in npc_media else {}),
             "can_edit_text": editable_message(m, member, m.id in cards),
             "role": "assistant" if m.author_id is None else "member",
             **({"agent_card": agents[m.id]} if m.id in agents else {}),
             "exhibit_id": m.exhibit_id, "place_invite_id": m.place_invite_id,
             **({"memory_source_key": m.memory_source_key, "memory_source_title": titles.get(m.memory_source_key)}
                if m.memory_source_key else {}),
             "activity_id": m.activity_id, "activity_withdrawn": bool(m.activity and m.activity.withdrawn),
             "reply_id": m.reply_id, "asset_id": m.asset_id, "sticker_id": m.sticker_id or None,
             **({"file": files[m.asset_id]} if m.asset_id in files else {}),
             "reactions": reactions.get(m.id, []),
             **({"memory_card": cards[m.id]} if m.id in cards else {}),
             "withdrawn": m.withdrawn, "created_at": m.created_at}
            for m in member.space.messages.select_related("activity").order_by("seq")
        ],
        "activities": [activity_data(x, milestones.get(x.id)) for x in activities],
        "anniversaries": list(member.space.anniversaries.filter(withdrawn=False).order_by("date", "id").values("id", "title", "date", "annual")),
        "wallet": wallet(member.space, member), "venues": venue_state(member.space), "pairroom": pairroom.room_state(member, tea_day), "art": artwork,
        "planet": world.planet_data(activities), "npc_notes": world.note_data(member.space.npc_notes.filter(visible=True)),
        **npc_snapshot(member.space),
        "export_requests": export_requests,
    }


class AnniversaryInput(Identified):
    title = serializers.CharField(max_length=180)
    date = serializers.DateField()
    annual = serializers.BooleanField()


@endpoint("POST")
def anniversaries(request, member):
    from .models import Anniversary
    data = parsed(AnniversaryInput, request)
    if not existing(Anniversary, data["id"], member.id, member.space_id):
        Anniversary.objects.create(space=member.space, author=member, **data)
    return {}


@endpoint("PATCH DELETE")
def anniversary_detail(request, member, anniversary_id):
    entry = member.space.anniversaries.filter(pk=anniversary_id).first()
    if not entry or (entry.withdrawn and request.method != "DELETE"):
        raise Problem("纪念日不存在", 404)
    if request.method == "DELETE":
        if not entry.withdrawn:
            entry.withdrawn = True
            entry.save(update_fields=["withdrawn"])
        return {}
    data = parsed(AnniversaryInput, request, partial=True)
    if "id" in data and data["id"] != entry.id:
        raise Problem("纪念日编号不能更改")
    for field in ("title", "date", "annual"):
        if field in data:
            setattr(entry, field, data[field])
    entry.save(update_fields=["title", "date", "annual"])
    return {}


def bind_pin(member, activity, data):
    label = data.get("place")
    if label not in activity.places:
        raise Problem("请选择这段活动已有的地点")
    if activity.status == "cancelled":
        raise Problem("已取消的活动不能关联坐标")
    if "location_id" in data:
        if "latitude" in data or "longitude" in data:
            raise Problem("请选择已有地点或输入一组坐标")
        location = member.space.locations.filter(pk=data["location_id"]).first()
        if not location:
            raise Problem("地点不存在", 404)
    else:
        if "latitude" not in data or "longitude" not in data:
            raise Problem("请提供完整的 WGS84 经纬度")
        location = world.anchor_for(member, label, data["latitude"], data["longitude"],
                                    data.get("kind", MapLocation.Kind.OTHER))
        if ("kind" in data and location.kind != data["kind"]
                and activity.location_links.filter(label=label, location=location).exists()):
            location.kind = data["kind"]
            location.save(update_fields=["kind"])
    return location, world.link_anchor(member, activity, label, location)


def apply_pins(member, activity, pins):
    seen = set()
    displaced = []
    for pin in pins:
        label = pin.get("place")
        if label in seen:
            raise Problem("一个活动地点不能提交两组坐标")
        seen.add(label)
        _, old_id = bind_pin(member, activity, pin)
        if old_id:
            displaced.append(old_id)
    world.orphan_cleanup(member.space, displaced)


@endpoint("PUT DELETE")
def activity_location(request, member, activity_id):
    activity = get_activity(member, activity_id)
    data = parsed(StopLabel if request.method == "DELETE" else StopInput, request)
    if request.method == "DELETE":
        world.unlink_stops(activity, activity.location_links.filter(label=data["place"]))
        return {}
    location, old_id = bind_pin(member, activity, data)
    world.orphan_cleanup(member.space, [old_id] if old_id else [])
    return {"location": world.anchor_data(location)}


class NpcNoteInput(serializers.Serializer):
    text = serializers.CharField(max_length=1200)


@endpoint("PUT DELETE")
def npc_note(request, member, npc_id):
    from .agent_turns import recheck_records
    mine = NpcNote.objects.filter(space=member.space, npc_id=npc_id, author=member)
    if request.method == "DELETE":
        mine.delete()
        recheck_records(member.space, {f"person/{npc_id}"})
        return {}
    text = parsed(NpcNoteInput, request)["text"]
    name = world.current_npc_name(member.space, npc_id)
    if not name:
        raise Problem("人物不在当前社交圈", 404)
    previous = mine.first()
    if previous is None or previous.text != text or not previous.visible:
        NpcNote.objects.update_or_create(space=member.space, npc_id=npc_id, author=member,
                                         defaults={"npc_name": name, "text": text, "visible": True})
        recheck_records(member.space, {f"person/{npc_id}"})
    return {}
