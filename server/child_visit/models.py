import uuid

from django.db import models


class VisitRoom(models.Model):
    # Plugin data points to the space in one direction. The host never owns the visit.
    space = models.OneToOneField("core.Space", primary_key=True, related_name="+", on_delete=models.CASCADE)
    first_enabled = models.BooleanField(default=False)
    second_enabled = models.BooleanField(default=False)
    next_invite_at = models.DateTimeField(null=True)
    manual_after = models.DateTimeField(null=True)
    visit_id = models.UUIDField(null=True)
    last_visit_id = models.UUIDField(null=True)
    expires_at = models.DateTimeField(null=True)
    first_accepted = models.BooleanField(default=False)
    second_accepted = models.BooleanField(default=False)
    generation = models.UUIDField(null=True)
    generation_until = models.DateTimeField(null=True)

    @property
    def both_enabled(self):
        return self.first_enabled and self.second_enabled

    @property
    def active(self):
        return self.visit_id is not None and self.first_accepted and self.second_accepted


class VisitLine(models.Model):
    room = models.ForeignKey(VisitRoom, related_name="lines", on_delete=models.CASCADE)
    key = models.UUIDField(default=uuid.uuid4)
    speaker = models.CharField(max_length=6, choices=[("first", "第一位成员"), ("second", "第二位成员"), ("child", "小孩")])
    text = models.CharField(max_length=600)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["room", "key"], name="child_visit_unique_line")]
