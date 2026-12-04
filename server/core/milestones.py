from rest_framework import serializers

from .api import Problem, Unchanged, endpoint, get_activity, parsed
from .models import ActivityMilestone
from .pairroom import today


class MilestoneSource(serializers.Serializer):
    title = serializers.CharField(max_length=180)
    date = serializers.DateField()
    status = serializers.ChoiceField(choices=["done", "journal"])


class Decision(serializers.Serializer):
    id = serializers.UUIDField()
    action = serializers.ChoiceField(choices=["propose", "confirm", "remove"])
    reason = serializers.CharField(max_length=200, required=False)
    source = MilestoneSource(required=False)
    expected_status = serializers.ChoiceField(choices=["proposed", "awarded"], required=False)

    def validate(self, data):
        if data["action"] == "propose" and not (data.get("reason") and data.get("source")):
            raise serializers.ValidationError("请选择记录并写下想纪念的原因")
        if data["action"] == "remove" and "expected_status" not in data:
            raise serializers.ValidationError("请确认要撤下的提议或纪念章")
        return data


def source(activity):
    day = (activity.actual_date or activity.date) if activity.status == "done" else activity.date
    return {"title": activity.title, "date": day, "status": activity.status}


def retire(proposals):
    # Retain the id as a tombstone. A delayed request cannot revive a removed proposal.
    proposals.update(withdrawn=True, title="", reason="")


def snapshot(row):
    return {"id": row.id, "status": "awarded" if row.confirmed_by_id else "proposed",
            "reason": row.reason, "proposer_id": row.proposer_id, "confirmed_by_id": row.confirmed_by_id,
            "title": row.title, "date": row.date}


def for_space(space, *, awarded_only=False):
    rows = ActivityMilestone.objects.filter(activity__space=space, activity__withdrawn=False, withdrawn=False)
    if awarded_only:
        rows = rows.filter(confirmed_by__isnull=False)
    return {row.activity_id: snapshot(row) for row in rows}


@endpoint("POST", versioned=True)
def decide(request, member, activity_id):
    activity = get_activity(member, activity_id)
    decision = parsed(Decision, request)
    key, action = decision["id"], decision["action"]
    previous = activity.milestones.filter(pk=key).first()
    live = activity.milestones.filter(withdrawn=False)
    if action == "remove":
        if previous is None or (previous.withdrawn and live.exists()):
            raise Problem("里程碑提议已改变，请刷新记录", 409)
        if previous.withdrawn:
            return Unchanged(milestone=None)
        if decision["expected_status"] != snapshot(previous)["status"]:
            raise Problem("提议状态已经变化，请重新确认", 409)
        retire(live.filter(pk=key))
        return {"milestone": None}

    if member.space.members.count() != 2:
        raise Problem("伴侣加入后才能一起确认里程碑", 409)
    agreed = source(activity)
    if agreed["status"] not in ("done", "journal") or not agreed["date"] or agreed["date"] > today():
        raise Problem("只能纪念已经发生、有日期的共同记录", 409)

    if action == "propose":
        if decision["source"] != agreed:
            raise Problem("记录已经改变，请重新查看后再提议", 409)
        if previous and not previous.withdrawn and previous.proposer_id == member.id and previous.reason == decision["reason"]:
            return Unchanged(milestone=snapshot(previous))
        if previous or live.exists():
            raise Problem("这轮提议已结束或记录已有提议，请刷新", 409)
        row = activity.milestones.create(id=key, proposer=member, reason=decision["reason"],
                                         title=agreed["title"], date=agreed["date"], source_status=agreed["status"])
        return {"milestone": snapshot(row)}

    if not previous or previous.withdrawn or (previous.title, previous.date, previous.source_status) != (
            agreed["title"], agreed["date"], agreed["status"]):
        raise Problem("里程碑提议已改变，请刷新记录", 409)
    if member.id == previous.proposer_id:
        raise Problem("请由另一位成员确认这枚里程碑纪念章", 403)
    if previous.confirmed_by_id:
        return Unchanged(milestone=snapshot(previous))
    previous.confirmed_by = member
    previous.save(update_fields=["confirmed_by"])
    return {"milestone": snapshot(previous)}
