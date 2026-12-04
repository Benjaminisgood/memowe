from django.db import models


def room_summary(kind, state):
    """The foreground chat needs status and exact code words, never the room content."""
    if not state:
        return {}
    phase = state.get("phase")
    summary = {"active": phase != "done", "has_result": kind in ("draw", "guess", "dinner") and phase == "done"}
    if kind == "listen":
        summary["acknowledged"] = phase == "active" and bool(state.get("acknowledged"))
    if kind == "guess":
        summary["source_id"] = state.get("source_id")
    if kind == "code":
        summary["codes"] = [{"id": rule["id"], "phrase": rule["phrase"]} for rule in state.get("rules", [])]
        summary["source_id"] = (state.get("event") or {}).get("source_id")
    return summary


class PlayRoom(models.Model):
    space = models.ForeignKey("core.Space", related_name="+", on_delete=models.CASCADE)
    kind = models.CharField(max_length=12)
    # Each seat records its own opt-in and the time from which recognition is permitted.
    preferences = models.JSONField(default=dict)
    state = models.JSONField(default=dict)
    summary = models.JSONField(default=dict)
    revision = models.PositiveBigIntegerField(default=0)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["space", "kind"], name="chat_play_space_kind")]
