from uuid import UUID

from django.db import transaction
from django.utils import timezone

from .models import ArtTask, Asset
from .storage import remove_assets


# Only these coarse subjects, never the original titles, chat or ticket bytes, enter a prompt.
TOPICS = {
    "dining": ("dining", "restaurant", "food", "吃饭", "美食", "面馆", "餐厅", "晚餐", "午餐", "咖啡"),
    "park": ("park", "nature", "outdoor", "公园", "散步", "爬山"),
    "cinema": ("cinema", "movie", "电影", "观影"),
    "journey": ("journey", "travel", "trip", "火车", "旅行", "车站", "出行"),
    "museum": ("museum", "gallery", "博物馆", "美术馆", "看展"),
    "remote": ("remote", "distance", "异地", "远程"),
}


def safe_topic(value):
    text = str(value or "").lower()[:400]
    for topic, markers in TOPICS.items():
        if any(marker in text for marker in markers):
            return topic
    return "memory"


def _reset(task, active, topic):
    old_id = task.result_id
    task.revision += 1
    task.active = active
    task.status = "queued"
    task.topic = topic
    task.available_at = timezone.now()
    task.attempts = 0
    task.result = task.lease = task.lease_until = task.remote_started_at = None
    task.remote_id = task.error_code = ""
    task.save()
    if old_id:
        remove_assets(Asset.objects.filter(id=old_id))


@transaction.atomic
def _enqueue(workspace_id, kind, subject_id, topic=""):
    task, created = ArtTask.objects.select_for_update().get_or_create(
        workspace_id=workspace_id, kind=kind, subject_id=str(subject_id),
        defaults={"available_at": timezone.now(), "topic": topic})
    if not created and (not task.active or task.topic != topic):
        _reset(task, True, topic)
    return task


@transaction.atomic
def enqueue_pair(workspace_id, member_ids):
    return [_enqueue(workspace_id, "resident", member) for member in member_ids]


def enqueue_creation(workspace_id, subject_id, prompt_context=""):
    return _enqueue(workspace_id, "scene", subject_id, safe_topic(prompt_context))


def enqueue_npc(workspace_id, npc_id):
    return _enqueue(workspace_id, "npc", npc_id)


@transaction.atomic
def invalidate(workspace_id, kind, subject_id):
    task = ArtTask.objects.select_for_update().filter(
        workspace_id=workspace_id, kind=kind, subject_id=str(subject_id), active=True).first()
    if task:
        _reset(task, False, "")
        if kind == "resident":
            for scene in ArtTask.objects.select_for_update().filter(workspace_id=workspace_id, kind="scene", active=True):
                _reset(scene, True, scene.topic)


@transaction.atomic
def revoke_workspace(workspace_id):
    # Uploaded evidence remains attributed to its owner for core's private export policy;
    # a closed workspace is inaccessible through the authenticated core API.
    for task in ArtTask.objects.select_for_update().filter(workspace_id=workspace_id, active=True):
        _reset(task, False, "")


def owns_asset(workspace_id, asset_id, author_id=None, *, include_files=True):
    try:
        parsed = UUID(str(asset_id))
    except (TypeError, ValueError):
        return False
    query = Asset.objects.filter(workspace_id=workspace_id, id=parsed, source="upload", visibility="shared")
    if not include_files:
        query = query.exclude(kind="file")
    if author_id is not None:
        query = query.filter(author_id=str(author_id))
    return query.exists()


def list_art(workspace_id):
    return [{"id": str(row.pk), "kind": row.kind, "subject_id": row.subject_id,
             "asset_id": str(row.result_id) if row.result_id else None, "status": row.status,
             "error_code": row.error_code or None}
            for row in ArtTask.objects.filter(workspace_id=workspace_id, active=True).order_by("kind", "subject_id")]

