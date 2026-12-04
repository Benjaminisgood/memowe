import io
import warnings
from pathlib import Path
from uuid import uuid4

from django.conf import settings
from django.core.files.base import ContentFile
from django.core.files.storage import FileSystemStorage
from django.db import transaction
from PIL import Image, ImageOps, UnidentifiedImageError
from pypdf import PdfReader
from pypdf.errors import PyPdfError

from .models import Asset, RemovedUpload

MAX_BYTES = 12 * 1024 * 1024
MAX_PIXELS = 24_000_000
IMAGE_FORMATS = {"JPEG", "PNG", "WEBP", "GIF"}


def storage():
    directory = getattr(settings, "MEMOWE_PRIVATE_ROOT", None) or settings.MEDIA_ROOT
    if not directory:
        directory = Path(settings.BASE_DIR) / "private-media"
    return FileSystemStorage(location=directory, file_permissions_mode=0o600, directory_permissions_mode=0o700)


def prepare(data, kind):
    """Keep PDF evidence intact. Share sanitized image pixels without GPS or embedded thumbnails."""
    if not 0 < len(data) <= MAX_BYTES:
        raise ValueError("附件须在 12 MiB 以内且不能为空")
    if kind == "file":
        return data, "application/octet-stream", ".bin"
    if data.startswith(b"%PDF-") and kind == "ticket":
        try:
            if b"%%EOF" not in data[-2048:]:
                raise ValueError
            pdf = PdfReader(io.BytesIO(data))
            if pdf.is_encrypted or not pdf.get_num_pages():
                raise ValueError
        except (PyPdfError, ValueError, IndexError, KeyError, RecursionError, OSError) as error:
            raise ValueError("请选取有效、未加密的 PDF") from error
        return data, "application/pdf", ".pdf"
    try:
        with warnings.catch_warnings(), Image.open(io.BytesIO(data)) as original:
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            if original.format not in IMAGE_FORMATS or original.width * original.height > MAX_PIXELS:
                raise ValueError("请选择不超过 2400 万像素的 JPEG、PNG、WebP 或 GIF 图片")
            image = ImageOps.exif_transpose(original)
            alpha = "A" in image.getbands() or "transparency" in image.info
            clean = image.convert("RGBA" if alpha else "RGB")
            clean.info.clear()
            output = io.BytesIO()
            if alpha or (original.format == "PNG" and kind != "photo"):
                clean.save(output, "PNG")
                mime, extension = "image/png", ".png"
            else:
                clean.save(output, "JPEG", quality=92)
                mime, extension = "image/jpeg", ".jpg"
    except (UnidentifiedImageError, Image.DecompressionBombError, Image.DecompressionBombWarning,
            OSError, SyntaxError) as error:
        raise ValueError("文件不是可读取的图片或票据 PDF") from error
    if output.tell() > MAX_BYTES:
        raise ValueError("处理后的图片超过 12 MiB，请缩小尺寸再试")
    return output.getvalue(), mime, extension


def attachment_name(name):
    leaf = Path(str(name or "").replace("\\", "/")).name
    clean = "".join(c for c in leaf if c.isprintable() and c not in '<>:"|?*').strip(" .")
    if len(clean) > 160:
        suffix = Path(clean).suffix[:20]
        clean = clean[:160 - len(suffix)] + suffix
    return clean or "文件"


def save_prepared(workspace_id, author_id, kind, source, name, prepared, asset_id=None, input_hash="",
                  visibility="shared", original=None):
    data, mime, extension = prepared
    asset_id = asset_id or uuid4()
    path = storage().save(f"{workspace_id}/{asset_id}{extension}", ContentFile(data))
    try:
        basename = Path(str(name or kind).replace("\\", "/")).stem[:140]
        basename = "".join(char for char in basename if char.isprintable())
        return Asset.objects.create(id=asset_id, workspace_id=workspace_id, author_id=str(author_id or ""),
            kind=kind, mime_type=mime, size=len(data), source=source, file_name=path, input_hash=input_hash,
            original_name=attachment_name(name) if kind == "file" else (basename or kind) + extension,
            visibility=visibility, original=original)
    except Exception:
        storage().delete(path)
        raise


@transaction.atomic
def remove_assets(queryset):
    upload_ids = queryset.filter(source="upload").values_list("id", flat=True)
    RemovedUpload.objects.bulk_create([RemovedUpload(id=i) for i in upload_ids], ignore_conflicts=True)
    names = list(queryset.values_list("file_name", flat=True))
    queryset.delete()
    if names:
        def unlink():
            for name in names:
                storage().delete(name)
        transaction.on_commit(unlink, robust=True)
