from hashlib import sha256
from uuid import UUID

from django.db import IntegrityError, transaction
from django.http import JsonResponse
from memowe.responses import PrivateFileResponse

from .models import Asset, RemovedUpload
from .sharing import Options, original_file, share_copy
from .storage import MAX_BYTES, attachment_name, prepare, save_prepared, storage


def upload(request, workspace_id, author_id):
    """Called only after the core API has authenticated and locked the active space."""
    if request.method != "POST":
        return JsonResponse({"error": "需要 POST 请求"}, status=405)
    item = request.FILES.get("file")
    kind = request.POST.get("kind", "photo")
    if kind not in ("photo", "ticket", "file") or item is None:
        return JsonResponse({"error": "需要 file 以及 photo、ticket 或 file 类型"}, status=400)
    if item.size > MAX_BYTES:
        return JsonResponse({"error": "单项附件上限为 12 MiB"}, status=413)
    asset_id = request.POST.get("id")
    try:
        asset_id = UUID(asset_id) if asset_id else None
    except ValueError:
        return JsonResponse({"error": "附件 id 需要 UUID"}, status=400)
    if asset_id and RemovedUpload.objects.filter(pk=asset_id).exists():
        return JsonResponse({"error": "这个附件编号已撤回"}, status=409)
    data = item.read(MAX_BYTES + 1)
    try:
        options = Options.parse(request.POST)
    except ValueError as error:
        return JsonResponse({"error": str(error)}, status=400)
    digest = options.fingerprint(data)
    local_share = request.FILES.get("share_file")
    if kind == "file" and (options != Options("shared", False, (), ()) or
                           set(request.FILES) != {"file"} or len(request.FILES.getlist("file")) != 1):
        return JsonResponse({"error": "聊天文件请上传一份共享附件"}, status=400)
    share_bytes = None
    if local_share:
        if not options.keep_original or options.pages or options.masks:
            return JsonResponse({"error": "本机分享版需要选择保留原件，并已在手机上完成编辑"}, status=400)
        if local_share.size > MAX_BYTES:
            return JsonResponse({"error": "分享版上限为 12 MiB"}, status=413)
        share_bytes = local_share.read(MAX_BYTES + 1)
        digest = sha256(digest.encode() + share_bytes).hexdigest()

    def repeat():
        existing = Asset.objects.filter(pk=asset_id, workspace_id=workspace_id, author_id=str(author_id),
                                        input_hash=digest, kind=kind, source="upload").first()
        if existing is None or (kind == "file" and existing.original_name != attachment_name(item.name)):
            return JsonResponse({"error": "附件编号已占用"}, status=409)
        return describe(existing, 200)

    if asset_id and Asset.objects.filter(pk=asset_id).exists():
        return repeat()
    original = None
    try:
        prepared = prepare(data, kind)
        shared = prepare(share_bytes, kind) if share_bytes is not None else share_copy(prepared, options)
        share_name = "分享照片" if kind == "photo" else "分享票面"
        name = share_name if share_bytes is not None or options.pages or options.masks else item.name
        with transaction.atomic():
            if options.keep_original:
                original = save_prepared(workspace_id, author_id, kind, "original", item.name,
                                         original_file(data, prepared), visibility="private")
            try:
                asset = save_prepared(workspace_id, author_id, kind, "upload", name, shared, asset_id,
                                      digest, visibility=options.visibility, original=original)
            except Exception:
                if original:
                    storage().delete(original.file_name)
                raise
    except ValueError as error:
        return JsonResponse({"error": str(error)}, status=400)
    except IntegrityError:
        if asset_id and Asset.objects.filter(pk=asset_id).exists():
            return repeat()
        raise
    return describe(asset, 201)


def metadata(asset):
    return {"id": str(asset.pk), "kind": asset.kind, "mime_type": asset.mime_type,
                         "size": asset.size, "name": asset.original_name, "visibility": asset.visibility,
                         "original_id": str(asset.original_id) if asset.original_id else None}


def describe(asset, status):
    return JsonResponse(metadata(asset), status=status)


def download(request, workspace_id, asset_id):
    if request.method != "GET":
        return JsonResponse({"error": "需要 GET 请求"}, status=405)
    asset = Asset.objects.filter(workspace_id=workspace_id, id=asset_id).first()
    if asset is None:
        return JsonResponse({"error": "附件不存在"}, status=404)
    try:
        stream = storage().open(asset.file_name, "rb")
    except FileNotFoundError:
        return JsonResponse({"error": "附件文件缺失"}, status=404)
    response = PrivateFileResponse(stream, as_attachment=asset.kind == "file" or asset.mime_type == "application/pdf",
                            filename=asset.original_name, content_type=asset.mime_type)
    response["Cache-Control"] = "private, no-store"
    response["X-Content-Type-Options"] = "nosniff"
    return response


def library(request, workspace_id, author_id):
    uploads = Asset.objects.filter(workspace_id=workspace_id, author_id=str(author_id), source="upload")
    cursor = request.GET.get("cursor")
    if cursor:
        try:
            entry = uploads.filter(pk=UUID(cursor)).first()
        except (ValueError, TypeError):
            entry = None
        if entry is None:
            return JsonResponse({"error": "翻页位置无效"}, status=400)
        from django.db.models import Q
        uploads = uploads.filter(Q(created_at__lt=entry.created_at) | Q(created_at=entry.created_at, id__lt=entry.id))
    rows = list(uploads.order_by("-created_at", "-id")[:51])
    return JsonResponse({"assets": [metadata(asset) for asset in rows[:50]],
                         "next_cursor": str(rows[49].id) if len(rows) > 50 else None})
