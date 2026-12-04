from uuid import UUID

from rest_framework import serializers

from artmedia.models import Asset
from .api import Identified, Problem, Unchanged, endpoint, existing, parsed
from .models import ChatSticker


PRESETS = {"hug": "抱抱充电", "night": "一起晚安", "cheer": "为你打气"}


class StickerInput(Identified):
    caption = serializers.CharField(max_length=36)
    style = serializers.ChoiceField(choices=tuple(PRESETS))
    asset_id = serializers.UUIDField(required=False, allow_null=True)


def library(space, author=None):
    stickers = space.stickers.order_by("-created_at", "id")
    if author is not None:
        stickers = stickers.filter(author=author)
    return [
        {"id": key, "caption": caption, "style": key, "asset_id": None, "author_id": None}
        for key, caption in PRESETS.items()
    ] + list(stickers.values("id", "caption", "style", "asset_id", "author_id"))


def validate_sticker(space, key):
    if key in PRESETS:
        return key
    try:
        key = UUID(key)
    except ValueError:
        raise Problem("这个表情不存在", 404)
    if not space.stickers.filter(pk=key).exists():
        raise Problem("这个表情不存在", 404)
    return str(key)


@endpoint("POST", versioned=True)
def create(request, member):
    data = parsed(StickerInput, request)
    sticker = existing(ChatSticker, data["id"], member.id, member.space_id)
    asset_id = data.get("asset_id")
    if sticker:
        if (sticker.caption, sticker.style, sticker.asset_id) != (data["caption"], data["style"], asset_id):
            raise Problem("这个表情编号已被使用", 409)
        return Unchanged()
    if asset_id and not Asset.objects.filter(
        pk=asset_id, workspace_id=member.space_id, author_id=str(member.id),
        kind="photo", source="upload", visibility="shared", mime_type__startswith="image/",
    ).exists():
        raise Problem("请选择自己上传的可共享照片", 404)
    ChatSticker.objects.create(space=member.space, author=member, **data)
    return {}
