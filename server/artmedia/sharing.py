"""Choices for a share copy. PDF crops and masks are flattened to fresh raster pages."""
import hashlib
import io
import json
import math
import threading
from dataclasses import dataclass

import pypdfium2 as pdfium
from PIL import Image, ImageDraw
from pypdf import PdfReader, PdfWriter

from .storage import MAX_BYTES

# PDFium requires serialized calls from threads in one process.
_pdf_lock = threading.Lock()


@dataclass(frozen=True)
class Options:
    visibility: str
    keep_original: bool
    pages: tuple
    masks: tuple

    @classmethod
    def parse(cls, values):
        visibility = values.get("visibility", "shared")
        keep = values.get("keep_original", "false")
        if visibility not in {"shared", "private"} or keep not in {"true", "false"}:
            raise ValueError("请选择有效的访问范围和原件选项")
        raw_pages = values.get("pages", "").strip()
        try:
            pages = tuple(int(item.strip()) for item in raw_pages.split(",")) if raw_pages else ()
            raw_masks = json.loads(values.get("redactions", "[]"))
        except (ValueError, TypeError) as error:
            raise ValueError("请检查页码和遮挡范围") from error
        if len(pages) > 8 or len(set(pages)) != len(pages) or any(page < 1 for page in pages):
            raise ValueError("请选择 1 至 8 个不重复的正数页码")
        if not isinstance(raw_masks, list) or len(raw_masks) > 64:
            raise ValueError("每次最多设置 64 个遮挡范围")
        masks = []
        for entry in raw_masks:
            if not isinstance(entry, dict) or not isinstance(entry.get("rect"), list) or len(entry["rect"]) != 4:
                raise ValueError("遮挡需要原文件页码 page 和四项 rect")
            page, rect = entry.get("page"), entry["rect"]
            if type(page) != int or page <= 0 or (pages and page not in pages):
                raise ValueError("遮挡位于未选的页")
            if not all(type(value) in (int, float) and math.isfinite(value) for value in rect):
                raise ValueError("遮挡坐标必须为数字")
            x0, y0, x1, y1 = rect
            if not (0 <= x0 < x1 <= 1 and 0 <= y0 < y1 <= 1):
                raise ValueError("遮挡范围须在页面之内")
            masks.append((page, tuple(rect)))
        return cls(visibility, keep == "true", pages, tuple(masks))

    def fingerprint(self, data):
        digest = hashlib.sha256(data)
        if self != Options("shared", False, (), ()):
            digest.update(json.dumps([self.visibility, self.keep_original, self.pages, self.masks]).encode())
        return digest.hexdigest()


def redact(image, page, masks):
    width, height = image.size
    brush = ImageDraw.Draw(image)
    for page_number, rect in masks:
        if page_number == page:
            x0, y0, x1, y1 = rect
            brush.rectangle((math.floor(x0 * width), math.floor(y0 * height),
                             math.ceil(x1 * width), math.ceil(y1 * height)), fill="black")


def pdf_share(data, options):
    writer = PdfWriter()
    try:
        with _pdf_lock, pdfium.PdfDocument(data) as document:
            pages = options.pages or tuple(range(1, min(len(document), 9) + 1))
            if any(page > len(document) for page in pages) or len(pages) > 8:
                raise ValueError("PDF 选页超出范围，每次最多分享 8 个处理后的页面")
            if any(page not in pages for page, _ in options.masks):
                raise ValueError("遮挡页不在分享范围")
            for number in pages:
                page = document[number - 1]
                try:
                    width, height = page.get_size()
                    if not min(width, height) > 0 or not math.isfinite(width + height):
                        raise ValueError("无法读取页面尺寸")
                    scale = min(2, 1800 / max(width, height))
                    bitmap = page.render(scale=scale, draw_annots=True)
                    try:
                        frame = bitmap.to_pil().convert("RGB")
                    finally:
                        bitmap.close()
                finally:
                    page.close()
                redact(frame, number, options.masks)
                flattened = io.BytesIO()
                frame.save(flattened, "PDF", resolution=72 * scale, quality=88)
                writer.add_page(PdfReader(io.BytesIO(flattened.getvalue())).pages[0])
    except pdfium.PdfiumError as error:
        raise ValueError("无法生成所选 PDF 的分享版") from error
    output = io.BytesIO()
    writer.write(output)
    if output.tell() > MAX_BYTES:
        raise ValueError("分享文件太大，请减少页数")
    return output.getvalue(), "application/pdf", ".pdf"


def share_copy(prepared, options):
    if not options.pages and not options.masks:
        return prepared
    data, mime, extension = prepared
    if mime == "application/pdf":
        return pdf_share(data, options)
    if options.pages not in ((), (1,)) or any(page != 1 for page, _ in options.masks):
        raise ValueError("图片只有一页")
    with Image.open(io.BytesIO(data)) as image:
        clean = image.convert("RGBA" if "A" in image.getbands() else "RGB")
        redact(clean, 1, options.masks)
        output = io.BytesIO()
        clean.save(output, "PNG" if extension == ".png" else "JPEG", quality=92)
    if output.tell() > MAX_BYTES:
        raise ValueError("分享图片过大")
    return output.getvalue(), mime, extension


def original_file(data, prepared):
    if prepared[1] == "application/pdf":
        return prepared
    with Image.open(io.BytesIO(data)) as picture:
        extensions = {"JPEG": ".jpg", "PNG": ".png", "WEBP": ".webp", "GIF": ".gif"}
        return data, Image.MIME[picture.format], extensions[picture.format]
