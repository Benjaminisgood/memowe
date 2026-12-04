"""Private messages attached to a point on one revision of a couple's landmark model."""
import hashlib
import io
import math
import struct
from pathlib import PurePath

from mutagen import MutagenError
from mutagen.mp4 import AtomError, Atoms, MP4Info
from rest_framework import serializers

from memowe.responses import PrivateFileResponse
from artmedia.storage import MAX_BYTES, prepare
from .api import Problem, Unchanged, endpoint, payload
from .models import PlaceVoiceNote
from .world import unlocked_locations


MAX_AUDIO_BYTES = 4 * 1024 * 1024
MAX_DURATION = 60
ANCHOR = ("anchor_x", "anchor_y", "anchor_z")
NOTE_FIELDS = ("id", "author_id", *ANCHOR, "model_version", "reply_to_id", "created_at", "kind", "text")


class NoteInput(serializers.Serializer):
    id = serializers.UUIDField()
    kind = serializers.ChoiceField(choices=("audio", "text", "photo"), default="audio")
    text = serializers.CharField(max_length=2000, allow_blank=True, default="")
    reply_to = serializers.UUIDField(required=False, allow_null=True)
    model_version = serializers.IntegerField(required=False, min_value=0)
    anchor_x = serializers.FloatField(required=False, min_value=0, max_value=1)
    anchor_y = serializers.FloatField(required=False, min_value=0, max_value=1)
    anchor_z = serializers.FloatField(required=False, min_value=0, max_value=1)


def location_for(member, key):
    location = unlocked_locations(member.space).filter(id=key).first()
    if location is None:
        raise Problem("这个共同地标未解锁或已移除", 404)
    return location


def note_data(row):
    row["reply_to"] = row.pop("reply_to_id")
    return row


def voice_bytes(upload):
    if PurePath(upload.name).suffix.lower() != ".m4a":
        raise Problem("请选择 M4A 格式的 AAC 录音", 415)
    if upload.size > MAX_AUDIO_BYTES:
        raise Problem("录音上限为 4 MiB", 413)
    raw = upload.read(MAX_AUDIO_BYTES + 1)
    if len(raw) != upload.size or raw[4:8] != b"ftyp":
        raise Problem("录音不是有效的 M4A 文件", 415)
    source = io.BytesIO(raw)
    try:
        atoms = Atoms(source)
        tracks = list(atoms[b"moov"].findall(b"trak"))
        if len(tracks) != 1 or not atoms[b"mdat"].datalength:
            raise ValueError("expected one audio track")
        if any(a.offset + a.length > len(raw) for a in atoms.atoms):
            raise ValueError("incomplete recording")
        info = MP4Info(atoms, source)
        # AAC Main, LC, SSR, LTP, HE, LD, HEv2 and ELD audio object types.
        if info.codec not in {f"mp4a.40.{n}" for n in (1, 2, 3, 4, 5, 23, 29, 39)} or not info.sample_rate:
            raise ValueError("expected AAC")
        if not 0 < info.length <= MAX_DURATION + 0.25:  # One final encoder frame may pad the recording.
            raise Problem("录音时长须在一分钟以内")
    except (MutagenError, AtomError, ValueError, KeyError, IndexError, struct.error, RecursionError, ArithmeticError, OSError) as exc:
        raise Problem("录音不是完整的 AAC 音频", 415) from exc
    return raw


def attachment(request, kind, text):
    files = request.FILES.getlist("file")
    if kind == "text":
        if not text or request.FILES:
            raise Problem("请填写留言文字")
        return b"", ""
    if len(files) != 1 or set(request.FILES) != {"file"}:
        raise Problem("请选择一张图片" if kind == "photo" else "请选择一段录音")
    if kind == "audio":
        if text:
            raise Problem("语音留言只支持录音")
        return voice_bytes(files[0]), "audio/mp4"
    if files[0].size > MAX_BYTES:
        raise Problem("图片上限为 12 MiB", 413)
    try:
        raw, mime, _ = prepare(files[0].read(MAX_BYTES + 1), "photo")
    except ValueError as exc:
        raise Problem(str(exc), 415) from exc
    return raw, mime


@endpoint("GET POST", versioned=True)
def notes(request, member, location_id, legacy=False):
    location = location_for(member, location_id)
    if request.method == "GET":
        rows = location.voice_notes.filter(withdrawn=False)
        if legacy:
            rows = rows.filter(kind="audio")
        return {"notes": [note_data(row) for row in rows.order_by("created_at", "id").values(*NOTE_FIELDS)]}
    if request.content_type == "application/json":
        form = NoteInput(data=payload(request))
    elif request.content_type == "multipart/form-data":
        form = NoteInput(data=request.POST)
    else:
        raise Problem("请提交留言文字或上传媒体文件", 415)
    if not form.is_valid():
        raise Problem("请检查留言内容、回复目标和挂点坐标")
    data = dict(form.validated_data)
    if legacy and data["kind"] != "audio":
        raise Problem("此入口只接收录音")
    reply = data.pop("reply_to", None)
    if not reply and ("model_version" not in data or not all(math.isfinite(data.get(k, math.nan)) for k in ANCHOR)):
        raise Problem("请在地点模型上选一个有效的挂点")
    raw, mime = attachment(request, data["kind"], data["text"])
    digest = hashlib.sha256(raw).hexdigest()
    prior = PlaceVoiceNote.objects.defer("content").filter(pk=data["id"]).first()
    if prior:
        if prior.location_id != location.id or prior.author_id != member.id:
            raise Problem("这个留言编号已使用", 409)
        if not prior.withdrawn and (
            prior.kind != data["kind"] or prior.text != data["text"] or prior.sha256 != digest or prior.reply_to_id != reply or
            (not reply and any(getattr(prior, k) != data[k] for k in (*ANCHOR, "model_version")))
        ):
            raise Problem("这个留言编号已用于其他内容", 409)
        return Unchanged(id=prior.id)
    if reply:
        parent = location.voice_notes.filter(id=reply, withdrawn=False).values(*ANCHOR, "model_version").first()
        if parent is None:
            raise Problem("要回复的留言已撤回或不存在", 404)
        data.update(parent)
    elif data["model_version"] != location.model_version:
        raise Problem("地点模型已更换，请重新选择挂点", 409)
    note = PlaceVoiceNote.objects.create(**data, location=location, author=member, reply_to_id=reply,
                                         sha256=digest, content=raw, mime_type=mime)
    return {"id": note.id}


@endpoint("GET")
def media(request, member, location_id, key, audio_only=False):
    location = location_for(member, location_id)
    notes = location.voice_notes.filter(id=key, withdrawn=False, kind__in=["audio"] if audio_only else ["audio", "photo"])
    note = notes.only("content", "mime_type").first()
    if note is None:
        raise Problem("这份留言附件已撤回或不存在", 404)
    extension = {"audio/mp4": "m4a", "image/jpeg": "jpg", "image/png": "png"}[note.mime_type]
    return PrivateFileResponse(io.BytesIO(bytes(note.content)), filename=f"{key}.{extension}", content_type=note.mime_type)


@endpoint("DELETE", versioned=True)
def remove(request, member, location_id, key):
    location = location_for(member, location_id)
    note = location.voice_notes.defer("content").filter(id=key).first()
    if note is None:
        raise Problem("留言不存在", 404)
    if note.author_id != member.id:
        raise Problem("只能撤回自己的留言", 403)
    if note.withdrawn:
        return Unchanged()
    note.withdrawn, note.content, note.sha256, note.text = True, b"", "", ""
    note.save(update_fields=["withdrawn", "content", "sha256", "text"])
    return {}


def write_archive(archive, member, personal):
    rows = PlaceVoiceNote.objects.filter(location__space=member.space, withdrawn=False)
    if personal:
        rows = rows.filter(author=member)
    else:
        rows = rows.filter(location__in=unlocked_locations(member.space))
    notes = []
    for row in rows.order_by("created_at", "id").values(*NOTE_FIELDS, "location_id", "content", "mime_type").iterator(chunk_size=1):
        content, mime = row.pop("content"), row.pop("mime_type")
        if row["kind"] != "text":
            path = (f"voice-notes/{row['id']}.m4a" if row["kind"] == "audio" else
                    f"place-notes/{row['id']}.{'png' if mime == 'image/png' else 'jpg'}")
            archive.writestr(path, bytes(content))
            row["path"] = path
        notes.append(note_data(row))
    exported = {note["id"] for note in notes}
    for note in notes:
        if note["reply_to"] not in exported:
            note["reply_to"] = None
    return notes
