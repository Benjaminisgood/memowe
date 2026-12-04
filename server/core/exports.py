import json
import shutil
import uuid
from datetime import timedelta
from pathlib import PurePosixPath
from tempfile import SpooledTemporaryFile
from zipfile import ZIP_DEFLATED, ZipFile

from django.core.serializers.json import DjangoJSONEncoder
from django.db.models import Q
from memowe.responses import PrivateFileResponse
from django.utils import timezone

from artmedia.models import ArtTask, Asset
from artmedia.storage import storage
from .api import Problem, activity_data, endpoint, member_data, wallet
from . import venues, pairroom, world, memory_cards, private_journals, voice_notes
from .models import ActivityLocation, Contribution, ExportRequest, LandmarkMiniature, LandmarkModel, MuseumExhibit, Space


def requests_for(space):
    rows = space.export_requests.filter(expires_at__gt=timezone.now()).order_by("-created_at")
    return [{"id": row.id, "requester_id": row.requester_id,
             "status": "approved" if row.approver_id else "pending",
             "created_at": row.created_at, "expires_at": row.expires_at}
            for row in rows if row.approved_version in (None, space.content_version)]


@endpoint("POST")
def export_request(request, member):
    if member.space.members.count() != 2:
        raise Problem("需要两位成员共同确认", 409)
    now = timezone.now()
    expired = member.space.export_requests.filter(Q(expires_at__lte=now)
        | (Q(approved_version__isnull=False) & ~Q(approved_version=member.space.content_version)))
    expired.delete()
    row = ExportRequest.objects.filter(space=member.space, requester=member).first()
    if not row:
        row = ExportRequest.objects.create(space=member.space, requester=member, expires_at=now + timedelta(days=1))
    return {"id": row.id}


@endpoint("POST")
def approve(request, member, request_id):
    row = member.space.export_requests.filter(pk=request_id, expires_at__gt=timezone.now()).first()
    if not row:
        raise Problem("导出申请不存在或已过期", 404)
    if row.requester_id == member.id:
        raise Problem("请由伴侣确认共同导出", 403)
    if row.approved_version is not None and row.approved_version != member.space.content_version:
        raise Problem("资料已更改，请重新发起申请", 409)
    row.approver = member
    row.approved_version = member.space.content_version
    row.art_ids = list(ArtTask.objects.filter(workspace_id=member.space_id, active=True,
                                               result_id__isnull=False).values_list("result_id", flat=True))
    row.art_ids = [str(key) for key in row.art_ids]
    row.save(update_fields=["approver", "approved_version", "art_ids"])
    return {}


def export_assets(member, shared_request, messages, contributions):
    library = Asset.objects.filter(workspace_id=member.space_id)
    if shared_request is None:
        return library.filter(author_id=str(member.id), source__in=["upload", "original"])
    attached = set(messages.exclude(asset_id=None).values_list("asset_id", flat=True))
    attached.update(contributions.exclude(asset_id=None).values_list("asset_id", flat=True))
    attached.update(member.space.stickers.exclude(asset_id=None).values_list("asset_id", flat=True))
    return library.filter(visibility="shared").filter(
        Q(pk__in=attached, source="upload") | Q(pk__in=shared_request.art_ids, source="generated")
    )


def build(member, shared_request):
    from .reactions import visible_reactions
    from .stickers import library
    from .agent_turns import snapshots as assistant_cards
    personal = shared_request is None
    space = member.space
    messages = space.messages.filter(withdrawn=False).order_by("seq")
    activities = space.activities.filter(withdrawn=False).prefetch_related("contributions", "visits", world.activity_links())
    contributions = Contribution.objects.filter(activity__space=space, withdrawn=False)
    if personal:
        messages = messages.filter(author=member)
        activities = activities.filter(author=member)
        contributions = contributions.filter(author=member)
    else:
        contributions = contributions.filter(activity__withdrawn=False)
    anchors = space.locations.all()
    links = ActivityLocation.objects.filter(activity__space=space, activity__withdrawn=False)
    notes = space.npc_notes.all()
    models = LandmarkModel.objects.filter(location__space=space).select_related("location").defer("content")
    miniatures = LandmarkMiniature.objects.filter(location__space=space).select_related("location").defer("preview")
    if personal:
        miniatures = miniatures.filter(author=member)
        anchors = anchors.filter(author=member)
        links = links.filter(author=member, location__author=member)
        notes = notes.filter(author=member)
        models = models.filter(author=member)
    else:
        notes = notes.filter(visible=True)
    from .milestones import for_space as milestones_for_space
    milestones = {} if personal else milestones_for_space(space, awarded_only=True)
    diary = []
    for entry in activities:
        data = activity_data(entry, milestones.get(entry.id))
        data.pop("contributions")  # Written experiences and contributions have their own authors.
        if personal:
            data["visits"] = [v for v in data["visits"] if v["member_id"] == member.id]
            data["locations"] = {link.label: link.location_id for link in entry.location_links.all()
                                 if link.author_id == member.id and link.location.author_id == member.id}
        diary.append(data)
    anniversaries = space.anniversaries.filter(withdrawn=False)
    if personal:
        anniversaries = anniversaries.filter(author=member)
    cards = {} if personal else assistant_cards(space)
    history = []
    for message in messages.values("id", "author_id", "created_at", "edited_at", "edit_version", "text", "reply_id", "activity_id",
                                   "exhibit_id", "asset_id", "sticker_id", "place_invite_id", "memory_source_key"):
        message["role"] = "member" if message["author_id"] else "assistant"
        if message["id"] in cards:
            message["agent_card"] = cards[message["id"]]
        history.append(message)
    manifest = {
        "format_version": 1, "scope": "personal" if personal else "shared",
        "members": [member_data(member)] if personal else [member_data(m) for m in space.members.all()],
        "messages": history,
        "stickers": library(space, member if personal else None),
        "message_reactions": list(visible_reactions(space, member if personal else None)),
        "anniversaries": list(anniversaries.values("id", "title", "date", "annual")),
        "activities": diary, "contributions": list(contributions.values("id", "activity_id", "author_id", "text", "asset_id")),
        "locations": [world.anchor_data(anchor) for anchor in anchors.order_by("id")],
        "activity_locations": list(links.order_by("activity_id", "label").values(
            "activity_id", "label", "location_id", "author_id")),
        "npc_notes": world.note_data(notes), "media": [], "location_models": [], "location_miniatures": [],
        "pairroom": pairroom.archive(space, member, personal),
        "memory_cards": memory_cards.archive(member, personal),
        "venues": venues.venue_state(space, personal=member if personal else None),
    }
    if personal:
        manifest["private_journals"] = private_journals.owned_entries(member)
        manifest["wallet"] = {"coins": space.members.get(pk=member.id).coins}
    else:
        from .npc_graph import snapshot as npc_snapshot
        manifest.update(npc_snapshot(space))
        manifest["agent_name"] = space.agent_name
        manifest["wallet"] = wallet(space)
        manifest["planet"] = world.planet_data(activities)
        manifest["art"] = list(ArtTask.objects.filter(
            workspace_id=space.id, active=True, result_id__in=shared_request.art_ids
        ).values("kind", "subject_id", "result_id", "revision"))
    stream = SpooledTemporaryFile(max_size=2 * 1024 * 1024)
    try:
        with ZipFile(stream, "w", ZIP_DEFLATED, allowZip64=True) as archive:
            from .npc_media import write_archive as archive_chat_models
            manifest["chat_models"] = archive_chat_models(archive, messages)
            manifest["place_notes"] = voice_notes.write_archive(archive, member, personal)
            audio = [note for note in manifest["place_notes"] if note["kind"] == "audio"]
            audio_ids = {note["id"] for note in audio}
            manifest["voice_notes"] = [
                {**note, "reply_to": note["reply_to"] if note["reply_to"] in audio_ids else None} for note in audio
            ]
            for model in models.order_by("location_id").iterator(chunk_size=32):
                path = f"models/{model.location_id}.glb"
                archive.writestr(path, bytes(model.content))
                manifest["location_models"].append({
                    **world.model_status(model.location, model)["model"], "location_id": model.location_id, "path": path,
                })
            for model in miniatures.order_by("location_id").iterator(chunk_size=1):
                path = f"miniatures/{model.location_id}.glb"
                archive.writestr(path, bytes(model.content))
                manifest["location_miniatures"].append({
                    **world.model_status(model.location, model, "miniature")["miniature"],
                    "location_id": model.location_id, "path": path,
                })
            exhibit_rows = {row["id"]: row for row in manifest["venues"]["exhibits"] if row["model"]}
            for exhibit in MuseumExhibit.objects.filter(pk__in=exhibit_rows).only("id", "content").iterator(chunk_size=1):
                path = f"exhibits/{exhibit.id}.glb"
                archive.writestr(path, bytes(exhibit.content))
                exhibit_rows[exhibit.id]["model"]["path"] = path
            for asset in export_assets(member, shared_request, messages, contributions):
                name = asset.original_name if asset.kind == "file" else asset.file_name
                path = "media/" + str(asset.id) + PurePosixPath(name).suffix
                try:
                    with storage().open(asset.file_name, "rb") as source, archive.open(path, "w", force_zip64=True) as dest:
                        shutil.copyfileobj(source, dest)
                except FileNotFoundError:
                    raise Problem("有附件缺失，修复服务器存储后再导出", 409)
                media = {"id": asset.id, "name": asset.original_name, "source": asset.source,
                         "kind": asset.kind, "path": path}
                if personal:
                    media.update(visibility=asset.visibility, original_id=asset.original_id)
                manifest["media"].append(media)
            archive.writestr("memowe.json", json.dumps(manifest, cls=DjangoJSONEncoder, ensure_ascii=False, indent=2))
            lines = ["Memowe · " + ("个人导出" if personal else "双方确认的共同导出"), ""]
            captions = {str(s["id"]): s["caption"] for s in manifest["stickers"]}
            names = {str(m["id"]): m["name"] for m in manifest["members"]}
            files = {str(m["id"]): m["name"] for m in manifest["media"] if m["kind"] == "file"}
            for message in manifest["messages"]:
                content = message["text"]
                if file_name := files.get(str(message["asset_id"])):
                    content = f"{content} [文件：{file_name}]".strip()
                if message["sticker_id"]:
                    label = captions.get(message["sticker_id"], "双人表情")
                    content = f"{content} [{label}]".strip()
                if content:
                    author = space.agent_name if message["role"] == "assistant" else names[str(message["author_id"])]
                    lines.append(f"{message['created_at']}  {author}  {content}")
            lines += ["", "记恋"]
            for a in diary:
                lines.append(f"{a['date'] or ''}  {a['title']}")
                if a["body"]:
                    lines.append(a["body"])
                if a["milestone"]:
                    lines.append(f"里程碑纪念章 · {a['milestone']['reason']}")
            if personal and manifest["private_journals"]:
                lines += ["", "仅自己可见的手记"]
                for entry in manifest["private_journals"]:
                    lines.append(f"{entry['date'] or ''}  {entry['title']}")
                    lines.append(entry["body"])
            lines += ["", "回应"] + [c["text"] for c in manifest["contributions"] if c["text"]]
            lines += ["", "地点坐标（WGS84）"] + [
                f"{loc['name']}  {loc['latitude']:.6f}, {loc['longitude']:.6f}" for loc in manifest["locations"]]
            lines += ["", "人物备注"] + [
                f"{note['npc_name']}  {note['text']}" for note in manifest["npc_notes"]]
            archive.writestr("回忆.txt", "\n".join(lines))
        stream.seek(0)
        return PrivateFileResponse(stream, as_attachment=True, filename="memowe-" + manifest["scope"] + ".zip",
                            content_type="application/zip")
    except BaseException:
        stream.close()
        raise


@endpoint("GET")
def download_export(request, member):
    locked = Space.objects.select_for_update().filter(pk=member.space_id, active=True).first()
    if not locked:
        raise Problem("空间已解绑", 401)
    member.space = locked
    scope = request.GET.get("scope", "personal")
    if scope == "personal":
        return build(member, None)
    if scope != "shared":
        raise Problem("未知的导出范围")
    try:
        key = uuid.UUID(request.GET.get("request_id", ""))
    except ValueError:
        raise Problem("请选择双方已确认的导出申请", 403)
    row = member.space.export_requests.filter(pk=key, approver__isnull=False, expires_at__gt=timezone.now(),
                                               approved_version=member.space.content_version).first()
    if not row:
        raise Problem("共同导出需要双方重新确认", 403)
    return build(member, row)


@endpoint("POST", authenticate=False)
def personal_recovery(request, _):
    # The recovery code can open only this member's authored archive, even after unpairing.
    from .api import RecoveryInput, digest, parsed
    from .models import Member

    recovery = digest(parsed(RecoveryInput, request)["recovery"])
    member = Member.objects.filter(recovery_hash=recovery).first()
    if not member:
        raise Problem("恢复码无效", 404)
    member.space = Space.objects.select_for_update().get(pk=member.space_id)
    if not Member.objects.filter(pk=member.id, recovery_hash=recovery).exists():
        raise Problem("恢复码已更新", 404)
    return build(member, None)
