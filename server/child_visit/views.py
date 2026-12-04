import secrets
import uuid
from datetime import timedelta

from django.db import transaction
from django.utils import timezone
from rest_framework import serializers

from core.api import Problem, endpoint, member_for_token, parsed
from core.models import Space

from . import persona
from .models import VisitLine, VisitRoom


INVITE_WINDOW = timedelta(hours=2)
IDLE_WINDOW = timedelta(hours=1)
MANUAL_COOLDOWN = timedelta(hours=1)
GENERATION_LEASE = timedelta(minutes=2)
MODEL_CONTEXT_LINES = 16


class ExplicitChoice(serializers.BooleanField):
    def to_internal_value(self, data):
        if not isinstance(data, bool):
            self.fail("invalid", input=data)
        return data


class Preference(serializers.Serializer):
    enabled = ExplicitChoice()


class VisitInput(serializers.Serializer):
    visit_id = serializers.UUIDField()


class Decision(VisitInput):
    accept = ExplicitChoice()


class Message(VisitInput):
    id = serializers.UUIDField()
    text = serializers.CharField(max_length=600)


def seats(member):
    return ("first", "second") if member.slot == 1 else ("second", "first")


def next_invitation(now):
    return now + timedelta(hours=6, seconds=secrets.randbelow(18 * 3600 + 1))


def invite_now(room, now):
    room.visit_id = uuid.uuid4()
    room.expires_at = now + INVITE_WINDOW
    room.first_accepted = room.second_accepted = False
    room.next_invite_at = None
    room.save()


def close(room, now):
    room.lines.all().delete()
    room.last_visit_id, room.visit_id = room.visit_id, None
    room.expires_at = room.generation = room.generation_until = None
    room.first_accepted = room.second_accepted = False
    room.manual_after = now + MANUAL_COOLDOWN
    room.next_invite_at = next_invitation(now) if room.both_enabled else None
    room.save()


def current_room(member, now):
    # The optional scheduler runs only on a plugin request. Concurrent readers
    # must agree on a single invitation once the persisted deadline has passed.
    room = VisitRoom.objects.select_for_update().filter(pk=member.space_id).first()
    if not room or not room.both_enabled:
        return room
    if room.visit_id and room.expires_at <= now:
        close(room, room.expires_at)
    if room.next_invite_at and room.next_invite_at <= now:
        invite_now(room, now)
    return room


def can_invite(room, now):
    return bool(room and room.both_enabled and not room.visit_id and
                (room.manual_after is None or room.manual_after <= now))


def snapshot(room, member, now, *, include_messages=True):
    mine, partner = seats(member)
    result = {
        "enabled": bool(room and getattr(room, mine + "_enabled")),
        "partner_enabled": bool(room and getattr(room, partner + "_enabled")),
        "can_invite": can_invite(room, now),
        "visit": None,
    }
    if room and room.both_enabled and room.visit_id:
        labels = {mine: "me", partner: "partner", "child": "child"}
        lines = []
        if include_messages and room.active:
            lines = reversed(list(room.lines.order_by("-id").values("key", "speaker", "text")[:100]))
        result["visit"] = {
            "id": room.visit_id, "status": "active" if room.active else "invited",
            "my_accepted": getattr(room, mine + "_accepted"), "partner_accepted": getattr(room, partner + "_accepted"),
            "expires_at": room.expires_at, "replying": bool(room.generation_until and room.generation_until > now),
            "messages": [{"id": line["key"], "speaker": labels[line["speaker"]], "text": line["text"]} for line in lines],
        }
    return result


def require_visit(room, key, active=False):
    if not room or not room.both_enabled or room.visit_id != key:
        raise Problem("这次来访已结束或无法查看", 404)
    if active and not room.active:
        raise Problem("等你们两人都同意这次来访，就可以一起聊天了", 409)


@endpoint("GET", broadcast=False, read_only=True)
def state(request, member, *, include_messages=True):
    # An uninstalled plugin or a space which never opted in has no storage side effects.
    if not VisitRoom.objects.filter(pk=member.space_id).exists():
        return snapshot(None, member, timezone.now())
    with transaction.atomic():
        now = timezone.now()
        return snapshot(current_room(member, now), member, now, include_messages=include_messages)


@endpoint("POST", broadcast=False)
def preferences(request, member):
    enabled = parsed(Preference, request)["enabled"]
    now = timezone.now()
    room = VisitRoom.objects.select_for_update().filter(pk=member.space_id).first()
    if not room:
        if not enabled:
            return snapshot(None, member, now)
        room = VisitRoom(space_id=member.space_id)
    mine, _ = seats(member)
    field = mine + "_enabled"
    if getattr(room, field) != enabled:
        setattr(room, field, enabled)
        if room.visit_id:
            close(room, now)
        else:
            room.next_invite_at = next_invitation(now) if room.both_enabled else None
            room.save()
    return snapshot(current_room(member, now), member, now)


@endpoint("POST", broadcast=False)
def invite(request, member):
    now = timezone.now()
    room = current_room(member, now)
    if not room or not room.both_enabled:
        raise Problem("需要你们两人分别开启插件", 409)
    if not room.visit_id:
        if not can_invite(room, now):
            raise Problem("让小孩玩一会儿吧，稍后可以再次邀请", 409)
        invite_now(room, now)
    return snapshot(room, member, now)


@endpoint("POST", broadcast=False)
def decision(request, member):
    data = parsed(Decision, request)
    now = timezone.now()
    room = current_room(member, now)
    if room and room.last_visit_id == data["visit_id"] and not data["accept"]:
        return snapshot(room, member, now)
    require_visit(room, data["visit_id"])
    if not data["accept"]:
        close(room, now)
    else:
        mine, _ = seats(member)
        field = mine + "_accepted"
        if not getattr(room, field):
            setattr(room, field, True)
            if room.active:
                room.expires_at = now + IDLE_WINDOW
                room.lines.create(speaker="child", text=persona.opening())
            room.save()
    return snapshot(room, member, now)


@endpoint("POST", broadcast=False)
def end(request, member):
    key = parsed(VisitInput, request)["visit_id"]
    now = timezone.now()
    room = current_room(member, now)
    if room and key == room.last_visit_id:
        return snapshot(room, member, now)
    require_visit(room, key)
    close(room, now)
    return snapshot(room, member, now)


def authenticated_room(request, member, now):
    # Lock the host space in the same order as authenticated host writes, and
    # recheck the token. Disconnect or credential rotation wins over an old reply.
    space = Space.objects.select_for_update().filter(pk=member.space_id, active=True).first()
    fresh = member_for_token(request.headers.get("Authorization", "")) if space else None
    if not fresh or fresh.pk != member.pk:
        raise Problem("请重新连接你们的空间", 401)
    return current_room(member, now)


@endpoint("POST", broadcast=False, read_only=True)
def message(request, member):
    data = parsed(Message, request)
    key, text = data["id"], data["text"]
    speaker, _ = seats(member)
    with transaction.atomic():
        now = timezone.now()
        room = authenticated_room(request, member, now)
        require_visit(room, data["visit_id"], active=True)
        prior = room.lines.filter(key=key).first()
        if prior:
            if prior.speaker != speaker or prior.text != text:
                raise Problem("这条发言的编号已使用", 409)
            return snapshot(room, member, now)
        if room.generation_until and room.generation_until > now:
            raise Problem("小孩正在想上一句，等一下再发吧", 409)
        generation = uuid.uuid4()
        room.generation, room.generation_until = generation, now + GENERATION_LEASE
        room.save(update_fields=["generation", "generation_until"])
        recent = list(room.lines.order_by("-id").values("speaker", "text")[:MODEL_CONTEXT_LINES - 1])
        history = [*reversed(recent), {"speaker": speaker, "text": text}]
    try:
        reply = persona.reply(history)
        with transaction.atomic():
            now = timezone.now()
            room = authenticated_room(request, member, now)
            require_visit(room, data["visit_id"], active=True)
            if room.generation != generation or room.generation_until <= now:
                raise Problem("这次回复已过期，请重新发送", 409)
            VisitLine.objects.bulk_create([
                VisitLine(room=room, key=key, speaker=speaker, text=text),
                VisitLine(room=room, speaker="child", text=reply),
            ])
            room.generation = room.generation_until = None
            room.expires_at = now + IDLE_WINDOW
            room.save(update_fields=["generation", "generation_until", "expires_at"])
            return snapshot(room, member, now)
    except Exception:
        # A provider failure is retryable. An old response can never release
        # a newer sender's reservation or recreate a closed visit.
        VisitRoom.objects.filter(pk=member.space_id, generation=generation).update(generation=None, generation_until=None)
        raise
