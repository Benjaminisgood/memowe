from collections import defaultdict

from rest_framework import serializers

from .api import Problem, Unchanged, endpoint, parsed
from .models import Message, MessageReaction
from .stickers import validate_sticker


class ReactionInput(serializers.Serializer):
    sticker_id = serializers.CharField(max_length=36)


def visible_reactions(space, author=None):
    rows = MessageReaction.objects.filter(message__space=space, message__withdrawn=False)
    if author is not None:
        rows = rows.filter(author=author)
    return rows.order_by("message_id", "author__slot").values("message_id", "author_id", "sticker_id")


def reactions_by_message(space):
    grouped = defaultdict(list)
    for row in visible_reactions(space):
        message_id = row.pop("message_id")
        grouped[message_id].append(row)
    return grouped


@endpoint("PUT DELETE", versioned=True)
def reaction(request, member, message_id):
    message = Message.objects.filter(id=message_id, space=member.space, withdrawn=False).first()
    if message is None:
        raise Problem("消息已撤回或不存在", 404)
    mine = message.reactions.filter(author=member)
    if request.method == "DELETE":
        removed, _ = mine.delete()
        return {} if removed else Unchanged()
    sticker = validate_sticker(member.space, parsed(ReactionInput, request)["sticker_id"])
    prior = mine.first()
    if prior is None:
        message.reactions.create(author=member, sticker_id=sticker)
    elif prior.sticker_id != sticker:
        prior.sticker_id = sticker
        prior.save(update_fields=["sticker_id"])
    else:
        return Unchanged()
    return {}
