import hashlib
import io
from pathlib import PurePosixPath

from artmedia.models import Asset
from artmedia.views import download as download_asset
from memowe.responses import PrivateFileResponse
from .api import MessageInput, Problem, endpoint
from .glb import MAX_BYTES, validate_glb
from .models import NpcChatAttachment


def describe(attachment):
    key = str(attachment.pk)
    return {"id": key, "kind": attachment.kind, "name": attachment.name, "url": f"/api/chat/npc-media/{key}"}


def metadata_for_messages(space, ids=None):
    media = NpcChatAttachment.objects.filter(message__space=space, message__withdrawn=False)
    if ids is not None:
        media = media.filter(pk__in=ids)
    return {str(item.pk): describe(item) for item in media.only("message_id", "name", "kind")}


def parse_model_message(request):
    upload = request.FILES.get("file")
    fields = {"id", "text", "utc_offset_minutes", "reply_id"}
    if (set(request.POST) - fields or set(request.FILES) != {"file"} or
            len(request.FILES.getlist("file")) != 1 or not upload or not 0 < upload.size <= MAX_BYTES):
        raise Problem("请附上一份 12 MiB 以内的 GLB 模型")
    serializer = MessageInput(data=request.POST)
    if not serializer.is_valid():
        raise Problem("消息编号、引用或文字格式有误")
    raw = upload.read(MAX_BYTES + 1)
    try:
        validate_glb(raw)
    except ValueError as exc:
        raise Problem(str(exc)) from exc
    stem = PurePosixPath(upload.name.replace(chr(92), "/")).stem
    name = "".join(c for c in stem if c.isprintable()).strip()[:150] or "模型"
    return serializer.validated_data, {"kind": "model", "name": name + ".glb",
                                       "content": raw, "digest": hashlib.sha256(raw).hexdigest()}


def link_chat_photo(message):
    shared = Asset.objects.filter(pk=message.asset_id, workspace_id=message.space_id,
                                  source="upload", kind="photo", visibility="shared").first()
    if shared:
        NpcChatAttachment.objects.create(message=message, photo=shared, kind="photo", name=shared.original_name)


@endpoint("GET")
def download(request, member, key):
    media = NpcChatAttachment.objects.filter(pk=key, message__space_id=member.space_id,
                                             message__withdrawn=False).defer("content").first()
    if not media:
        raise Problem("聊天附件已撤回或无法查看", 404)
    if media.kind == "photo":
        return download_asset(request, member.space_id, media.photo_id)
    response = PrivateFileResponse(io.BytesIO(bytes(media.content)), filename=media.name,
                                   content_type="model/gltf-binary")
    response["X-Content-Type-Options"] = "nosniff"
    return response


def write_archive(archive, messages):
    # Photos are already included with their ordinary chat attachment in the media archive.
    media = NpcChatAttachment.objects.filter(kind="model", message__in=messages)
    models = []
    for item in media.iterator(chunk_size=1):
        path = f"chat-models/{item.pk}.glb"
        archive.writestr(path, bytes(item.content))
        models.append({"message_id": str(item.pk), "name": item.name, "path": path})
    return models
