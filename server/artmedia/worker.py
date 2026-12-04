import io
from bisect import bisect_left, bisect_right
from datetime import timedelta
from itertools import accumulate
from uuid import uuid4

import requests
from PIL import Image
from django.db import connection, transaction
from django.db.models import Q
from django.utils import timezone

from .comfy import ProviderFailure
from .models import ArtTask
from .storage import prepare, save_prepared

LEASE_SECONDS = 240
MODEL_TIMEOUT = timedelta(minutes=40)
MAX_FAILURES = 4


@transaction.atomic
def claim():
    now = timezone.now()
    task = (ArtTask.objects.select_for_update(skip_locked=connection.features.has_select_for_update_skip_locked)
            .filter(active=True, status__in=["queued", "running"], available_at__lte=now)
            .filter(Q(lease__isnull=True) | Q(lease_until__lte=now)).order_by("available_at", "id").first())
    if not task:
        return None
    lease = uuid4()
    # The update predicate also avoids sharing a lease on engines without SELECT FOR UPDATE.
    rows = ArtTask.objects.filter(pk=task.pk, revision=task.revision, lease=task.lease,
                                  active=True).update(lease=lease, lease_until=now + timedelta(seconds=LEASE_SECONDS),
                                                      status="running")
    if rows:
        task.lease = lease
        return task


def current(task):
    return ArtTask.objects.filter(pk=task.pk, active=True, revision=task.revision, lease=task.lease)


def defer(task, seconds, **updates):
    current(task).update(lease=None, lease_until=None, available_at=timezone.now() + timedelta(seconds=seconds),
                         **updates)


def fail(task, code, clear_remote):
    attempts = task.attempts + 1
    retry = attempts < MAX_FAILURES
    changes = {"status": "queued" if retry else "failed", "attempts": attempts, "error_code": code}
    if clear_remote:
        changes.update(remote_id="", remote_started_at=None)
    defer(task, min(15 * (2 ** attempts), 300), **changes)


def residents(task):
    jobs = ArtTask.objects.filter(workspace_id=task.workspace_id, kind="resident", active=True).order_by("subject_id")
    return [job.result for job in jobs.select_related("result") if job.status == "ready" and job.result_id]


def check_illustration(data):
    """Reject visually empty model output, including transparent RGB hidden under zero alpha."""
    with Image.open(io.BytesIO(data)) as image:
        image.thumbnail((96, 96), Image.Resampling.BOX)
        sample = image.convert("RGBa" if image.mode == "RGBA" else "RGB")
    count = sample.width * sample.height
    trim = count // 500  # Ignore isolated hot/dark pixels at either end of a channel.
    for band in sample.split():
        cumulative = list(accumulate(band.histogram()))
        low = bisect_right(cumulative, trim)
        high = bisect_left(cumulative, count - trim)
        if high - low > 4:
            return
    raise ProviderFailure("blank_model_output")


def publish(task, prepared):
    if not current(task).exists():
        return
    check_illustration(prepared[0])
    # Keep decoding out of the database transaction. A revocation can occur during the check.
    with transaction.atomic():
        current_task = current(task).select_for_update().first()
        if not current_task:
            return
        asset = save_prepared(task.workspace_id, "", "art", "generated", task.kind, prepared)
        current_task.result = asset
        current_task.status = "ready"
        current_task.error_code = ""
        current_task.lease = current_task.lease_until = None
        current_task.save(update_fields=["result", "status", "error_code", "lease", "lease_until"])


def process_one(provider):
    if provider is None:
        return False
    task = claim()
    if task is None:
        return False
    try:
        if not task.remote_id:
            references = residents(task) if task.kind == "scene" else []
            if task.kind == "scene" and len(references) != 2:
                defer(task, 8, status="queued")
                return True
            remote = provider.submit(task, references)
            defer(task, 2, remote_id=remote, remote_started_at=timezone.now(), status="running")
        elif timezone.now() - task.remote_started_at >= MODEL_TIMEOUT:
            fail(task, "model_timeout", clear_remote=True)
        else:
            image = provider.fetch(task.remote_id)
            if image is None:
                defer(task, 3, status="running")
            else:
                publish(task, prepare(image, "art"))
    except requests.RequestException:
        # A polling outage can be resumed against the same model-side job.
        fail(task, "model_connection", clear_remote=False)
    except (ProviderFailure, ValueError, KeyError, IndexError, OSError) as error:
        code = str(error) if isinstance(error, ProviderFailure) else "invalid_model_input_or_output"
        fail(task, code, clear_remote=True)
    return True
