"""Persistent, server-authored chat turns and two-person decisions."""
import logging
import uuid
from datetime import timedelta

from django.db import transaction
from django.db.models import F, Q
from django.utils import timezone
from rest_framework import serializers

from .api import Problem, Unchanged, endpoint, notify, parsed
from .agent_identity import is_mentioned
from .models import Activity, AgentEvidence, AgentTurn, ChatMemoryCard, Message, Space
from . import chat_agent, chat_edits, mention_planner, npc_agent
from .push import queue_message

logger = logging.getLogger(__name__)
ACTIONS = {"journal": "写手记", "new_plan": "新建约定", "exhibit": "制作展品",
           "edit_plan": "修改约定", "edit_exhibit": "修改展品"}


def enqueue(prompt, offset):
    if not is_mentioned(prompt.text, prompt.space.agent_name):
        return
    reply = Message.objects.create(id=uuid.uuid4(), space_id=prompt.space_id, author=None, reply=prompt,
                                   text="正在等 AI 回复")
    AgentTurn.objects.create(prompt=prompt, reply=reply, utc_offset_minutes=offset)


def card(turn):
    plan = turn.plan
    tool = plan.get("tool", "")
    return {"id": turn.reply_id, "requester_id": turn.prompt.author_id, "status": turn.status, "tool": tool,
            "revision": turn.prompt.edit_version,
            "proposed": plan["result"] if tool in ACTIONS else {},
            "approved_by": turn.approved_by, "declined_by": turn.declined_by_id, "result_id": turn.result_id,
            "citations": plan.get("result", {}).get("citations", [])}


def snapshots(space):
    rows = AgentTurn.objects.filter(prompt__space=space, reply__withdrawn=False).select_related("prompt")
    return {t.reply_id: card(t) for t in rows}


def mark_changed(space_id):
    Space.objects.filter(pk=space_id).update(content_version=F("content_version") + 1)
    notify(space_id)


def invalidate(turn, reason):
    # Do not turn an already executed action back into an executable proposal.
    if turn.status not in ("applied", "declined"):
        turn.status = "stale"
    turn.plan = {}
    turn.lease = turn.lease_until = None
    turn.save(update_fields=["plan", "status", "lease", "lease_until"])
    turn.reply.text = "" if turn.reply.withdrawn else reason
    turn.reply.save(update_fields=["text"])
    turn.evidence.all().delete()


def withdraw_source(message, reason="这张卡引用的消息已撤回"):
    frontier, seen = [message.seq], set()
    while frontier:
        affected = AgentTurn.objects.filter(
            Q(prompt__seq__in=frontier) | Q(sources__seq__in=frontier),
            prompt__space_id=message.space_id,
        ).exclude(pk__in=seen).select_related("reply").distinct()
        frontier = []
        for turn in affected:
            seen.add(turn.pk)
            invalidate(turn, reason)
            frontier.append(turn.reply.seq)


def respond_to_edit(message, offset):
    # Existing dependents and in-flight workers must drop the old text first.
    withdraw_source(message, "这张卡引用的消息已编辑")
    turn = AgentTurn.objects.select_related("reply").filter(prompt=message).first()
    if turn is None:
        enqueue(message, offset)
    elif turn.status != "applied" and is_mentioned(message.text, message.space.agent_name):
        turn.status, turn.utc_offset_minutes = "queued", offset
        turn.declined_by, turn.approved_by = None, []
        turn.sources.clear()
        turn.save(update_fields=["status", "utc_offset_minutes", "approved_by", "declined_by"])
        turn.reply.text = "正在等 AI 回复"
        turn.reply.save(update_fields=["text"])


def activity_keys(activity):
    from .memory_search import context_links
    return {f"activity/{activity.id}", f"candidate-plan/{activity.id}",
            *(f"{kind}/{key}" for kind, key, _ in context_links(activity.space, activity)),
            *(f"card/{key}" for key in ChatMemoryCard.objects.filter(journal=activity).values_list("pk", flat=True))}


def recheck_records(space, keys, *, exclude=None):
    turns = (AgentTurn.objects.filter(prompt__space=space, evidence__key__in=keys)
             .exclude(pk=exclude).distinct().select_related("prompt__author", "prompt__space", "reply"))
    for turn in turns:
        try:
            mention_planner.verify_sources(turn.prompt, turn.plan)
        except Problem:
            invalidate(turn, "引用的资料已修改或撤回")
            withdraw_source(turn.reply)


def claim():
    now = timezone.now()
    available = Q(status="queued") | Q(status="working", lease_until__lte=now)
    candidate = AgentTurn.objects.filter(available, prompt__space__active=True, prompt__withdrawn=False
        ).order_by("prompt__seq").values_list("pk", "prompt__space_id").first()
    if not candidate:
        return None
    key, space_id = candidate
    with transaction.atomic():
        if not Space.objects.select_for_update().filter(pk=space_id, active=True).first():
            return None
        turn = AgentTurn.objects.filter(available, pk=key, prompt__withdrawn=False).first()
        if turn is None:
            return None
        turn.status = "working"
        turn.lease, turn.lease_until = uuid.uuid4(), now + timedelta(minutes=5)
        turn.save(update_fields=["status", "lease", "lease_until"])
        mark_changed(space_id)
        return key, space_id, turn.lease


def process_one():
    job = claim()
    if not job:
        return False
    key, space_id, lease = job
    turn = AgentTurn.objects.select_related("prompt__author", "prompt__space").get(pk=key)
    problem = plan = None
    try:
        plan = mention_planner.plan_turn(turn.prompt, turn.utc_offset_minutes)
    except Problem as exc:
        problem = exc
    except Exception:
        logger.exception("AI planning failed for turn %s", key)
        problem = Problem("聊天 AI 暂时无法回复，请稍后重试", 502)

    # No model requests run under this lock. A replaced lease, a withdrawal, or
    # a disconnected relationship invalidates the worker's result.
    with transaction.atomic():
        if not Space.objects.select_for_update().filter(pk=space_id, active=True).first():
            return True
        turn = AgentTurn.objects.select_related("prompt__author", "prompt__space", "reply").filter(
            pk=key, status="working", lease=lease, prompt__withdrawn=False).first()
        if turn is None:
            return True
        if problem is None:
            try:
                mention_planner.verify_sources(turn.prompt, plan)
                if plan["tool"] == npc_agent.EDIT:
                    with transaction.atomic():
                        receipt, turn.result_id = npc_agent.commit(turn.prompt, plan["result"])
                    # The receipt describes the completed change, independent of later edits to the graph.
                    del plan["npc_context_version"]
                    plan["result"] = {"text": receipt}
            except Problem as exc:
                problem = exc
        if problem:
            turn.status = "stale" if problem.status in (404, 409) else "failed"
            text = problem.message
        else:
            if plan["tool"] == npc_agent.EDIT:
                recheck_records(turn.prompt.space, {"npc-graph"}, exclude=turn.pk)
            turn.plan = plan
            ids = plan["message_ids"] + plan.get("quoted_ids", [])
            turn.sources.set(Message.objects.filter(space_id=space_id, id__in=ids))
            keys = {*(v["key"] for v in plan.get("memory_refs", [])),
                    *(f"card/{v}" for v in plan.get("card_versions", {})), *plan.get("candidate_versions", {})}
            if plan.get("npc_context_version"):
                keys.add("npc-graph")
            if plan["tool"] in chat_edits.EDIT_TOOLS:
                prefix = "candidate-plan" if plan["tool"] == "edit_plan" else "candidate-exhibit"
                keys.add(f"{prefix}/{plan['result']['target_id']}")
            AgentEvidence.objects.bulk_create([AgentEvidence(turn=turn, key=k) for k in keys])
            tool, result = plan["tool"], plan["result"]
            if tool == npc_agent.EDIT:
                turn.status = "applied"
            else:
                turn.status = "review" if tool in ACTIONS else "answered"
            text = (f"提议{ACTIONS[tool]}：{result['title']}" if turn.status == "review" else result["text"])
            queue_message(turn.reply)
        turn.reply.text = text
        turn.reply.save(update_fields=["text"])
        turn.lease = turn.lease_until = None
        turn.save(update_fields=["status", "plan", "lease", "lease_until", "result_id"])
        mark_changed(space_id)
    return True


def visible_turn(member, key):
    turn = AgentTurn.objects.select_related("prompt__author", "prompt__space", "reply").filter(
        pk=key, prompt__space_id=member.space_id, reply__withdrawn=False).first()
    if turn is None:
        raise Problem("这张 AI 卡片已移除或无法查看", 404)
    return turn


class Decision(serializers.Serializer):
    decision = serializers.ChoiceField(choices=["approve", "decline"])
    revision = serializers.IntegerField(min_value=0, default=0)


@endpoint("POST", versioned=True)
def review(request, member, key):
    data = parsed(Decision, request)
    decision = data["decision"]
    turn = visible_turn(member, key)
    if data["revision"] != turn.prompt.edit_version:
        raise Problem("请求已编辑，请查看最新提案后再审核", 409)
    voter = str(member.id)
    if turn.status in ("applied", "declined", "stale"):
        return Unchanged(agent_card=card(turn))
    if turn.status != "review":
        raise Problem("这张卡当前无需审核", 409)
    if voter in turn.approved_by:
        if decision != "approve":
            raise Problem("你已经同意了这张卡", 409)
        return Unchanged(agent_card=card(turn))
    if decision == "decline":
        turn.status, turn.declined_by = "declined", member
        turn.save(update_fields=["status", "declined_by"])
        return {"agent_card": card(turn)}

    try:
        mention_planner.verify_sources(turn.prompt, turn.plan)
        # A new savepoint prevents a failed write from leaving a partial result.
        with transaction.atomic():
            turn.approved_by = [*turn.approved_by, voter]
            members = {str(i) for i in member.space.members.values_list("id", flat=True)}
            if len(members) == 2 and set(turn.approved_by) == members:
                record = chat_agent.perform_action(turn)
                turn.status, turn.result_id = "applied", record.pk
                if isinstance(record, Activity):
                    turn.reply.activity = record
                else:
                    turn.reply.exhibit = record
                tool = turn.plan["tool"]
                turn.reply.is_edit_notice = True
                turn.reply.text = (chat_edits.change_summary(tool, turn.plan["result"]) if tool in chat_edits.EDIT_TOOLS
                                   else f"已{ACTIONS[tool]}：{record.title}")
                turn.reply.save(update_fields=["activity", "exhibit", "text", "is_edit_notice"])
                if tool in chat_edits.EDIT_TOOLS:
                    keys = activity_keys(record) if isinstance(record, Activity) else {f"candidate-exhibit/{record.pk}"}
                    recheck_records(member.space, keys, exclude=turn.pk)
            turn.save(update_fields=["approved_by", "status", "result_id"])
    except Problem as exc:
        # Persist this stale state and notify both phones even if synchronization
        # had not yet delivered the target edit to either of them.
        turn.refresh_from_db()
        invalidate(turn, exc.message)
    return {"agent_card": card(turn)}


@endpoint("POST", versioned=True)
def retry(request, member, key):
    turn = visible_turn(member, key)
    if turn.prompt.author_id != member.id:
        raise Problem("只能重试自己发起的请求", 403)
    if turn.status != "failed":
        return Unchanged(agent_card=card(turn))
    turn.status = "queued"
    turn.save(update_fields=["status"])
    turn.reply.text = "正在等 AI 回复"
    turn.reply.save(update_fields=["text"])
    return {"agent_card": card(turn)}


@endpoint("POST", read_only=True)
def retired(request, member):
    raise Problem("请在聊天中 @AI，行动由两人共同确认", 410)
