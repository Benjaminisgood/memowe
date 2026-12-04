"""Local ComfyUI adapter. Only generated resident art is sent as a scene reference."""
import hashlib
import io
import json
import os
from pathlib import Path
from urllib.parse import urlparse

import requests
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageOps

from .storage import MAX_BYTES, storage

TIMEOUT = (5, 30)


class ProviderFailure(Exception):
    pass


class ComfyUI:
    def __init__(self, url, checkpoint):
        self.url = url.rstrip("/")
        self.checkpoint = checkpoint
        self.session = requests.Session()
        self.session.trust_env = False

    @classmethod
    def configured(cls):
        url = os.environ.get("MEMOWE_COMFY_URL", "").strip()
        checkpoint = os.environ.get("MEMOWE_COMFY_CHECKPOINT", "").strip()
        if not (url and checkpoint):
            return None
        parsed = urlparse(url)
        if parsed.scheme not in ("http", "https") or not parsed.hostname:
            raise ValueError("MEMOWE_COMFY_URL 需要可信的 ComfyUI HTTP 地址")
        return cls(url, checkpoint)

    def _post(self, route, **kwargs):
        response = self.session.post(self.url + route, timeout=TIMEOUT, **kwargs)
        response.raise_for_status()
        return response.json()

    def submit(self, task, reference_assets):
        template = "scene" if task.kind == "scene" else "portrait"
        override = os.environ.get(f"MEMOWE_COMFY_{template.upper()}_WORKFLOW")
        path = Path(override) if override else Path(__file__).with_name("workflows") / f"{template}.json"
        graph = json.loads(path.read_text())
        reference = ""
        if task.kind == "scene":
            buffer = reference_sheet(reference_assets)
            key = hashlib.sha256(buffer).hexdigest()
            payload = self._post("/upload/image", files={"image": (key + ".png", buffer, "image/png")},
                                 data={"type": "input", "subfolder": "memowe", "overwrite": "false"})
            reference = "/".join(piece for piece in [payload.get("subfolder"), payload["name"]] if piece)
        seed = int.from_bytes(hashlib.sha256(f"{task.id}/{task.revision}".encode()).digest()[:6], "big")
        replacements = {"$CHECKPOINT": self.checkpoint, "$PROMPT": prompt_for(task),
                        "$SEED": seed, "$REFERENCE": reference}
        if task.kind == "scene":
            negative = ("white margins, page border, open book, watermark, text, blurry faces, "
                        "distorted anatomy, extra arms, extra characters")
            if task.topic != "remote":
                negative += ", panels, split screen, center seam"
            replacements["$SCENE_NEGATIVE"] = negative
        for node in graph.values():
            for name, item in node["inputs"].items():
                if isinstance(item, str) and item in replacements:
                    node["inputs"][name] = replacements[item]
        payload = self._post("/prompt", json={"prompt": graph, "client_id": str(task.id)})
        job_id = str(payload["prompt_id"])
        if not job_id or "/" in job_id or len(job_id) > 128:
            raise ProviderFailure("invalid_job_id")
        return job_id

    def fetch(self, remote_id):
        response = self.session.get(self.url + "/history/" + remote_id, timeout=TIMEOUT)
        response.raise_for_status()
        entry = response.json().get(remote_id)
        if not entry:
            return None
        if entry.get("status", {}).get("status_str") == "error":
            raise ProviderFailure("model_failed")
        for output in entry.get("outputs", {}).values():
            for image in output.get("images", []):
                if image.get("type") != "output":
                    continue
                params = {key: image[key] for key in ("filename", "subfolder", "type")}
                with self.session.get(self.url + "/view", params=params, stream=True, timeout=TIMEOUT) as media:
                    media.raise_for_status()
                    result = io.BytesIO()
                    for chunk in media.iter_content(64 * 1024):
                        if result.tell() + len(chunk) > MAX_BYTES:
                            raise ProviderFailure("output_too_large")
                        result.write(chunk)
                    return result.getvalue()
        if entry.get("status", {}).get("completed"):
            raise ProviderFailure("missing_model_output")
        return None


def reference_sheet(assets):
    if len(assets) != 2:
        raise ValueError("场景需要两个已定稿角色")
    size = (1024, 768)
    ramp = Image.linear_gradient("L")
    light = Image.blend(ramp.resize(size), ramp.transpose(Image.Transpose.ROTATE_90).resize(size), 0.2)
    sheet = ImageOps.colorize(light, black="#d9e4df", white="#c4a893")
    crop_size = (536, 602)
    mask = Image.new("L", crop_size)
    ImageDraw.Draw(mask).ellipse((50, 50, 485, 551), fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(19))
    for asset, position in zip(assets, [(64, 57), (424, 101)]):
        with storage().open(asset.file_name, "rb") as source, Image.open(source) as image:
            bust = ImageOps.fit(image.convert("RGBA"), crop_size, method=Image.Resampling.LANCZOS,
                                centering=(0.5, 0.4))
            alpha = ImageChops.multiply(mask, bust.getchannel("A"))
            sheet.paste(bust.convert("RGB"), position, alpha)
    buffer = io.BytesIO()
    sheet.save(buffer, format="PNG")
    return buffer.getvalue()


def prompt_for(task):
    # The pair shares an art style. Each character's independent seed determines their appearance.
    palette = ("teal", "coral", "indigo", "ochre", "sage green", "plum")
    accent = palette[hashlib.sha256(task.workspace_id.bytes).digest()[0] % len(palette)]
    style = f"Rounded ink outlines, flat cartoon shading, a {accent} accent."
    if task.kind == "scene":
        actions = {
            "dining": "sharing a meal at the same restaurant table",
            "park": "walking side by side through park gardens",
            "cinema": "sitting together in a cinema facing the screen",
            "journey": "looking over a travel map together",
            "museum": "admiring a painting together in a museum gallery",
            "remote": "waving to one another on a video call, split view of their two rooms",
        }
        action = actions.get(task.topic, "turning toward one another")
        composition = "Video call illustration." if task.topic == "remote" else "Single continuous illustration, one shared setting."
        return (f"{composition} Two distinct fictional adults from the reference, {action}. "
                f"Keep both faces, hairstyles and clothing recognizable. {style}")
    return ("One friendly illustrated fictional adult with visible expressive eyes, nose and mouth. "
            "Centered head-and-shoulders character portrait facing the viewer, plain softly colored background. "
            "Hand-painted 2D animation, soft light on the face. "
            f"Invent distinctive features, hairstyle and clothes, with a {accent} clothing detail.")
