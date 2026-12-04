"""Send generic activity notifications. No chat or activity text enters the outbox payload."""
import os
import re
import secrets
import time
from datetime import timedelta
from functools import lru_cache

import httpx
import jwt
from django.db import connection, transaction
from django.utils import timezone
from rest_framework import serializers

from .api import Problem, digest, endpoint, parsed
from .models import Device, PushJob


BODY = "你们的空间有新动态"


class DeviceInput(serializers.Serializer):
    platform = serializers.ChoiceField(choices=["ios", "android"])
    provider = serializers.ChoiceField(choices=["apns", "fcm", "gateway"])
    token = serializers.CharField(max_length=4096)
    revocation_key = serializers.CharField(min_length=32, max_length=128, required=False)


@endpoint("POST DELETE", broadcast=False)
def devices(request, member):
    values = parsed(DeviceInput, request)
    provider, token = values["provider"], values["token"]
    if provider == "apns":
        if values["platform"] != "ios" or not re.fullmatch(r"[0-9a-fA-F]{32,256}", token):
            raise Problem("无效的 Apple 设备令牌")
        token = token.lower()
    elif provider == "fcm" and values["platform"] != "android":
        raise Problem("FCM 注册应来自 Android 设备")
    key = {"provider": provider, "token_hash": digest(token)}
    if request.method == "DELETE":
        Device.objects.filter(member=member, **key).delete()
        return {}
    revocation_key = values.get("revocation_key") or secrets.token_urlsafe(32)
    entry, _ = Device.objects.select_for_update().get_or_create(**key, defaults={
        "member": member, "platform": values["platform"], "token": token,
    })
    if entry.member_id != member.id:
        raise Problem("此设备已绑定其他成员", 409)
    entry.revoke_hash = digest(revocation_key)
    entry.save(update_fields=["revoke_hash"])
    return {"revocation_key": revocation_key}


@endpoint("POST", authenticate=False)
def revoke_device(request, _):
    values = parsed(DeviceInput, request)
    if not values.get("revocation_key"):
        raise Problem("需要设备本次登记的注销凭证", 400)
    token = values["token"].lower() if values["provider"] == "apns" else values["token"]
    entry = Device.objects.select_for_update().filter(provider=values["provider"], token_hash=digest(token),
                                                   revoke_hash=digest(values["revocation_key"])).first()
    if entry:
        entry.delete()
    return {}


def queue_message(msg):
    now = timezone.now()
    recipients = Device.objects.filter(member__space_id=msg.space_id).exclude(member_id=msg.author_id)
    PushJob.objects.bulk_create(
        [PushJob(device=dev, message=msg, available_at=now) for dev in recipients],
        ignore_conflicts=True,
    )


def configured():
    providers = []
    if all(os.environ.get("MEMOWE_APNS_" + key) for key in ("TEAM_ID", "KEY_ID", "KEY_FILE", "TOPIC")):
        providers.append("apns")
    if os.environ.get("MEMOWE_FCM_PROJECT"):
        providers.append("fcm")
    if os.environ.get("MEMOWE_PUSH_GATEWAY_URL") and os.environ.get("MEMOWE_PUSH_GATEWAY_TOKEN"):
        providers.append("gateway")
    return providers


@lru_cache(maxsize=1)
def apns_client():
    return httpx.Client(http2=True, timeout=10)


@lru_cache(maxsize=2)
def apns_auth(key_file, team, key_id, period):
    with open(key_file, encoding="utf-8") as source:
        return jwt.encode({"iss": team, "iat": int(time.time())}, source.read(),
                          algorithm="ES256", headers={"kid": key_id})


@lru_cache(maxsize=1)
def cloud_credentials():
    import google.auth
    credentials, _ = google.auth.default(scopes=["https://www.googleapis.com/auth/firebase.messaging"])
    return credentials


def send(device):
    if device.provider == "apns":
        host = "api.sandbox.push.apple.com" if os.environ.get("MEMOWE_APNS_SANDBOX") == "1" else "api.push.apple.com"
        auth = apns_auth(os.environ["MEMOWE_APNS_KEY_FILE"], os.environ["MEMOWE_APNS_TEAM_ID"],
                         os.environ["MEMOWE_APNS_KEY_ID"], int(time.time()) // 2400)
        result = apns_client().post(f"https://{host}/3/device/{device.token}",
            headers={"authorization": "bearer " + auth, "apns-topic": os.environ["MEMOWE_APNS_TOPIC"],
                     "apns-push-type": "alert", "apns-priority": "10"},
            json={"aps": {"alert": {"title": "Memowe", "body": BODY}, "sound": "default"}})
        if result.status_code == 410 or (result.status_code == 400 and result.json().get("reason")
                                          in {"BadDeviceToken", "DeviceTokenNotForTopic"}):
            return "unregistered"
    elif device.provider == "fcm":
        from google.auth.transport.requests import Request
        credentials = cloud_credentials()
        if not credentials.valid:
            credentials.refresh(Request())
        project = os.environ["MEMOWE_FCM_PROJECT"]
        result = httpx.post(f"https://fcm.googleapis.com/v1/projects/{project}/messages:send", timeout=12,
            headers={"Authorization": "Bearer " + credentials.token},
            json={"message": {"token": device.token, "notification": {"title": "Memowe", "body": BODY}}})
        if result.status_code in (400, 404):
            details = result.json().get("error", {}).get("details", [])
            if any(d.get("errorCode") == "UNREGISTERED" for d in details):
                return "unregistered"
    else:
        result = httpx.post(os.environ["MEMOWE_PUSH_GATEWAY_URL"], timeout=12,
            headers={"Authorization": "Bearer " + os.environ["MEMOWE_PUSH_GATEWAY_TOKEN"]},
            json={"token": device.token, "platform": device.platform, "title": "Memowe", "body": BODY})
        if result.status_code == 410:
            return "unregistered"
    return "accepted" if result.is_success else "retry"


def process_one():
    providers = configured()
    if not providers:
        return False
    now = timezone.now()
    # Claim in a short transaction. A crash before provider acknowledgement releases the lease later.
    with transaction.atomic():
        jobs = PushJob.objects.select_for_update(skip_locked=connection.features.has_select_for_update_skip_locked)
        job = jobs.filter(status="waiting", available_at__lte=now, device__provider__in=providers,
                          device__member__space__active=True, message__withdrawn=False).order_by("available_at", "pk").first()
        if not job:
            return False
        job.available_at = now + timedelta(minutes=3)
        job.attempts += 1
        job.save(update_fields=["available_at", "attempts"])
    device = Device.objects.filter(pk=job.device_id, member__space__active=True).first()
    if not device or not PushJob.objects.filter(pk=job.pk, message__withdrawn=False).exists():
        return True
    try:
        result = send(device)
    except (ValueError, OSError, httpx.HTTPError, jwt.PyJWTError):
        result = "retry"
    except Exception as error:
        from google.auth.exceptions import GoogleAuthError
        if not isinstance(error, GoogleAuthError):
            raise
        result = "retry"
    if result == "unregistered":
        device.delete()
    else:
        if result == "accepted":
            state = "accepted"
        elif job.attempts >= 6:
            state = "failed"
        else:
            state = "waiting"
        PushJob.objects.filter(pk=job.pk, attempts=job.attempts).update(
            status=state, available_at=timezone.now() + timedelta(seconds=min(3600, 15 * 2 ** job.attempts)))
    return True
