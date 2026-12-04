"""The enterable landmark and its bounded map miniature have independent revisions."""
import hashlib
import io
from dataclasses import dataclass
from pathlib import PureWindowsPath

from django.db import transaction
from django.db.models import F
from django.views.decorators.csrf import csrf_exempt

from memowe.responses import PrivateFileResponse
from . import glb, world
from .api import Problem, endpoint, member_for_token, notify, payload
from .models import LandmarkMiniature, LandmarkModel, Space


def _version(value):
    if isinstance(value, str) and len(value) <= 10 and value.isascii() and value.isdecimal():
        value = int(value)
    if type(value) is not int or not 0 <= value < 2**31:
        raise Problem("需要有效的 expected_version")
    return value


def _location(member, key, slot):
    locations = (world.unlocked_locations(member.space) if slot == "miniature"
                 else member.space.locations.filter(links__activity__withdrawn=False,
                                                   links__activity__status__in=("planned", "done")))
    found = locations.filter(pk=key).first()
    if not found:
        raise Problem("这个地标不存在或尚未解锁", 404)
    return found


@dataclass
class Upload:
    expected: int
    name: str
    content: bytes
    digest: str
    preview: bytes | None = None


def _read_upload(request):
    if request.content_type != "multipart/form-data":
        raise Problem("请用 multipart/form-data 上传模型", 415)
    version = _version(request.POST.get("expected_version"))
    file = request.FILES.get("file")
    if not file:
        raise Problem("请选择一个 GLB 文件")
    if file.size > glb.MAX_BYTES:
        raise Problem("GLB 文件不能超过 12 MiB", 413)
    data = file.read()
    name = "".join(c for c in PureWindowsPath(file.name).name if c.isprintable())[:180] or "landmark.glb"
    return Upload(version, name, data, hashlib.sha256(data).hexdigest())


def _owner(model, member):
    if model and model.author_id != member.id:
        raise Problem("仅上传该模型的成员可以更换或删除", 403)


def _is_replay(upload, model, version):
    if model and upload.digest == model.sha256 and upload.expected in (version, version - 1):
        return True
    if upload.expected != version:
        raise Problem("地标模型已有更新，请刷新后重试", 409)
    return False


def _validate(data):
    try:
        glb.validate_glb(data)
    except ValueError as exc:
        raise Problem(str(exc)) from exc


def _render(data):
    from .miniature_preview import PreviewUnavailable, render_preview
    try:
        return render_preview(data)
    except PreviewUnavailable as exc:
        raise Problem("地图缩景预览服务暂时不可用，请稍后重试", 503) from exc
    except ValueError as exc:
        raise Problem(str(exc), 422) from exc


def _file(data, filename, content_type, digest):
    response = PrivateFileResponse(io.BytesIO(data), filename=filename, content_type=content_type)
    response["ETag"] = f'"{digest}"'
    return response


@csrf_exempt
def miniature(request, location_id):
    if request.method == "POST":
        return _prepare_miniature(request, location_id)
    return model(request, location_id, slot="miniature")


@endpoint("POST", read_only=True)
def _prepare_miniature(request, member, location_id):
    location = _location(member, location_id, "miniature")
    record = LandmarkMiniature.objects.filter(location=location).defer("content", "preview").first()
    _owner(record, member)
    upload = _read_upload(request)
    if _is_replay(upload, record, location.miniature_version):
        return world.model_status(location, record, "miniature")
    _validate(upload.content)
    # Rendering can take seconds. Only the short commit below locks the couple's space.
    upload.preview = _render(upload.content)
    return model(request, location_id, slot="miniature", prepared=upload)


@endpoint("GET POST DELETE", broadcast=False)
def model(request, member, location_id, slot="model", prepared=None):
    miniature = slot == "miniature"
    cls = LandmarkMiniature if miniature else LandmarkModel
    version_field = f"{slot}_version"
    location = _location(member, location_id, slot)
    version = getattr(location, version_field)
    rows = cls.objects.filter(location=location)
    if request.method == "GET":
        row = rows.only("sha256", "content").first()
        if not row:
            raise Problem("该地标没有自定义模型", 404)
        return _file(bytes(row.content), f"{slot}.glb", "model/gltf-binary", row.sha256)
    model = rows.defer(*(["content", "preview"] if miniature else ["content"])).first()
    _owner(model, member)
    if request.method == "DELETE":
        expected = _version(payload(request).get("expected_version"))
        if not model and expected in (version, version - 1):
            return world.model_status(location, None, slot)
        if expected != version:
            raise Problem("地标模型已有更新，请刷新后重试", 409)
        model.delete()
        model = None
    else:
        upload = prepared or _read_upload(request)
        if _is_replay(upload, model, version):
            return world.model_status(location, model, slot)
        if not prepared:
            _validate(upload.content)
        model = model or cls(location=location, author=member)
        model.name, model.sha256, model.content = upload.name, upload.digest, upload.content
        model.size = len(upload.content)
        if miniature:
            model.preview = upload.preview
            model.preview_sha256 = hashlib.sha256(upload.preview).hexdigest()
            model.preview_size = len(upload.preview)
        model.save()
    setattr(location, version_field, version + 1)
    location.save(update_fields=[version_field])
    Space.objects.filter(pk=member.space_id).update(content_version=F("content_version") + 1)
    notify(member.space_id)
    return world.model_status(location, model, slot)


@endpoint("GET", read_only=True)
def miniature_preview(request, member, location_id):
    location = _location(member, location_id, "miniature")
    rows = LandmarkMiniature.objects.filter(location=location)
    requested_hash = request.GET.get("sha256")
    if requested_hash is not None:
        rows = rows.filter(sha256=requested_hash)
    row = rows.defer("content").first()
    if row is None:
        raise Problem("缩景已更新或已移除", 404)
    if not row.preview:
        # Models carried over from before miniatures existed are rendered on first view.
        source = rows.filter(pk=row.pk, sha256=row.sha256).values_list("content", flat=True).first()
        if source is None:
            raise Problem("缩景已更新或已移除", 404)
        data = _render(bytes(source))
        with transaction.atomic():
            if not Space.objects.select_for_update().filter(pk=member.space_id, active=True).exists():
                raise Problem("请重新连接你们的空间", 401)
            current = member_for_token(request.headers.get("Authorization", ""))
            if not current or current.id != member.id:
                raise Problem("设备凭据已更新", 401)
            _location(current, location_id, "miniature")
            same_version = rows.filter(pk=row.pk, sha256=row.sha256)
            changed = same_version.filter(preview__isnull=True).update(
                preview=data, preview_size=len(data), preview_sha256=hashlib.sha256(data).hexdigest())
            if changed:
                Space.objects.filter(pk=member.space_id).update(content_version=F("content_version") + 1)
                notify(member.space_id)
            row = same_version.only("preview", "preview_sha256").first()
            if row is None:
                raise Problem("缩景已更新或已移除", 404)
    return _file(bytes(row.preview), "miniature.png", "image/png", row.preview_sha256)
