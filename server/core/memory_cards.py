"""Two signed recollections, revealed when both authors have submitted."""
import uuid

from django.db.models import Prefetch
from rest_framework import serializers

from .api import Identified, Problem, Unchanged, endpoint, get_activity, parsed, withdraw_contribution
from .models import Activity, ChatMemoryCard, Contribution, Message
from .push import queue_message

DEFAULT_PROMPT = "你最想记住哪个瞬间？"


class CardInput(Identified):
    prompt = serializers.CharField(max_length=120, default=DEFAULT_PROMPT)
    date = serializers.DateField()
    activity_id = serializers.UUIDField(required=False)


class AnswerInput(serializers.Serializer):
    text = serializers.CharField(max_length=600, trim_whitespace=False)

    def validate_text(self, value):
        if not value.strip():
            raise serializers.ValidationError("请写下你记得的一幕")
        return value


class JournalInput(serializers.Serializer):
    title = serializers.CharField(max_length=180)


def visible_cards(space):
    return ChatMemoryCard.objects.filter(message__space=space, message__withdrawn=False).select_related(
        "message", "activity", "journal",
    ).prefetch_related(Prefetch("journal_lines", queryset=Contribution.objects.filter(withdrawn=False),
                                to_attr="collected_lines"))


def get_card(member, key):
    card = visible_cards(member.space).filter(pk=key).first()
    if not card:
        raise Problem("这张回忆卡已撤回或无法查看", 404)
    return card


def card_answers(card):
    if card.journal_id:
        return {str(line.author_id): line.text for line in card.collected_lines}
    return card.answers


def answer_rows(answers, viewer_id=None):
    return [{"author_id": key, "text": value} for key, value in answers.items()
            if viewer_id is None or key == str(viewer_id)]


def snapshots(member):
    result = {}
    for card in visible_cards(member.space):
        answers = card_answers(card)
        revealed = bool(card.journal_id) or len(answers) == 2
        result[card.pk] = {
            "id": card.pk, "prompt": card.message.text, "date": card.date,
            "activity_id": card.activity_id if card.activity_id and not card.activity.withdrawn else None,
            "activity_title": card.activity.title if card.activity_id and not card.activity.withdrawn else "",
            "count": len(answers), "answers": answer_rows(answers, None if revealed else member.id),
            "journal_id": card.journal_id if card.journal_id and not card.journal.withdrawn else None,
            "journal_withdrawn": bool(card.journal_id and card.journal.withdrawn),
        }
    return result


def archive(member, personal):
    result = []
    for card in visible_cards(member.space):
        own = card.message.author_id == member.id
        answers = card_answers(card)
        if personal and not own and str(member.id) not in answers:
            continue
        result.append({
            "message_id": card.pk, "date": card.date,
            **({"prompt": card.message.text} if own or not personal else {}),
            "answers": (answer_rows(answers, member.id) if personal else
                        answer_rows(answers) if card.journal_id or len(answers) == 2 else []),
        })
    return result


def start(member, key, prompt, date, activity=None):
    prior = Message.objects.filter(id=key).first()
    if prior:
        card = ChatMemoryCard.objects.filter(pk=key).first()
        if (prior.space_id != member.space_id or prior.author_id != member.id or prior.withdrawn
                or not card or card.activity_id != (activity.id if activity else None) or prior.text != prompt):
            raise Problem("这张回忆卡的编号已使用", 409)
        return Unchanged(id=key)
    if activity:
        card = ChatMemoryCard.objects.select_related("message").filter(activity=activity).first()
        if card:
            if card.message.withdrawn:
                raise Problem("这次活动的回忆卡已撤回", 409)
            return Unchanged(id=card.pk)
    message = Message.objects.create(id=key, author=member, space=member.space, text=prompt)
    ChatMemoryCard.objects.create(message=message, activity=activity, date=date)
    queue_message(message)
    return {"id": key}


def after_outing(member, activity):
    # A later date edit, retry or transition back to done must not repost a withdrawn card.
    if not ChatMemoryCard.objects.filter(activity=activity).exists():
        start(member, uuid.uuid4(), DEFAULT_PROMPT, activity.actual_date, activity)


@endpoint("POST", versioned=True)
def create(request, member):
    data = parsed(CardInput, request)
    activity = get_activity(member, data["activity_id"]) if "activity_id" in data else None
    if activity and activity.status != "done":
        raise Problem("活动发生后就能一起写回忆", 409)
    return start(member, data["id"], data["prompt"], activity.actual_date if activity else data["date"], activity)


@endpoint("POST DELETE", versioned=True)
def answer(request, member, key):
    card = get_card(member, key)
    author = str(member.id)
    answers = card_answers(card)
    if request.method == "DELETE":
        if author not in answers:
            return Unchanged()
        if card.journal_id:
            line = next(line for line in card.collected_lines if line.author_id == member.id)
            withdraw_contribution(card.journal, line)
        else:
            del card.answers[author]
            card.save(update_fields=["answers"])
            from .agent_turns import recheck_records
            recheck_records(member.space, {f"card/{card.pk}"})
        return {}
    text = parsed(AnswerInput, request)["text"]
    if author in answers:
        if answers[author] == text:
            return Unchanged()
        raise Problem("你已经在这张卡上写过了", 409)
    if card.journal_id:
        raise Problem("这张卡已收藏，无法重新提交原话", 409)
    card.answers[author] = text
    card.save(update_fields=["answers"])
    return {}


def both_answers(card):
    answers = card_answers(card)
    if len(answers) != 2:
        raise Problem("等双方都写好后就能收藏", 409)
    return answers


@endpoint("POST", read_only=True)
def suggest_title(request, member, key):
    raise Problem("请更新客户端，在双人聊天中引用回忆卡并 @AI 起名。", 410)


@endpoint("POST", versioned=True)
def collect(request, member, key):
    card = get_card(member, key)
    title = parsed(JournalInput, request)["title"]
    if card.journal_id:
        if card.journal.withdrawn:
            raise Problem("这篇手记已撤回", 409)
        return Unchanged(id=card.journal_id)
    answers = both_answers(card)
    journal = Activity.objects.create(id=uuid.uuid4(), space=member.space, author=member, status="journal",
                                      title=title, date=card.date, source=card.message)
    Contribution.objects.bulk_create([
        Contribution(id=uuid.uuid4(), activity=journal, memory_card=card, author_id=author, text=text)
        for author, text in answers.items()
    ])
    card.journal, card.answers = journal, {}
    card.save(update_fields=["journal", "answers"])
    return {"id": journal.id}
