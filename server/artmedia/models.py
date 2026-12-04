import uuid

from django.db import models


class Asset(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    workspace_id = models.UUIDField(db_index=True)
    author_id = models.CharField(max_length=128, blank=True)
    kind = models.CharField(max_length=16)
    mime_type = models.CharField(max_length=80)
    size = models.PositiveIntegerField()
    file_name = models.CharField(max_length=240)
    original_name = models.CharField(max_length=160)
    source = models.CharField(max_length=20)
    visibility = models.CharField(max_length=12, default="shared")
    original = models.OneToOneField("self", null=True, on_delete=models.SET_NULL, related_name="share_copy")
    input_hash = models.CharField(max_length=64, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)


class ArtTask(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    workspace_id = models.UUIDField(db_index=True)
    kind = models.CharField(max_length=16)
    subject_id = models.CharField(max_length=128)
    topic = models.CharField(max_length=40, blank=True)
    status = models.CharField(max_length=16, default="queued")
    active = models.BooleanField(default=True)
    revision = models.PositiveIntegerField(default=1)
    result = models.OneToOneField(Asset, null=True, on_delete=models.SET_NULL)
    lease = models.UUIDField(null=True)
    lease_until = models.DateTimeField(null=True)
    available_at = models.DateTimeField(db_index=True)
    attempts = models.PositiveIntegerField(default=0)
    remote_id = models.CharField(max_length=128, blank=True)
    remote_started_at = models.DateTimeField(null=True)
    error_code = models.CharField(max_length=40, blank=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["workspace_id", "kind", "subject_id"], name="unique_subject_art")
        ]


class RemovedUpload(models.Model):
    """Prevent an obsolete offline upload from restoring a discarded private file."""
    id = models.UUIDField(primary_key=True, editable=False)
    removed_at = models.DateTimeField(auto_now_add=True)
