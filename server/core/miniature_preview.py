"""Render an authenticated landmark's validated GLB once when its appearance changes."""
import io
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image


class PreviewUnavailable(Exception):
    pass


def blender_binary():
    configured = os.environ.get("MEMOWE_BLENDER")
    mac_app = "/Applications/Blender.app/Contents/MacOS/Blender"
    return shutil.which(configured or "blender") or (mac_app if not configured and Path(mac_app).is_file() else None)


def render_preview(blob):
    binary = blender_binary()
    if not binary:
        raise PreviewUnavailable("地图缩景预览服务尚未配置 Blender")
    script = Path(__file__).with_name("render_landmark.py").resolve()
    with TemporaryDirectory(prefix="memowe-miniature-") as folder:
        path = Path(folder)
        (path / "miniature.glb").write_bytes(blob)
        try:
            process = subprocess.run(
                [binary, "--background", "--factory-startup", "--disable-autoexec", "--threads", "2",
                 "--python-exit-code", "11", "--python", str(script)],
                cwd=path, env={"PATH": os.defpath, "HOME": folder, "TMPDIR": folder, "OMP_NUM_THREADS": "2"},
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=50, check=False,
            )
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise PreviewUnavailable("地图缩景预览暂时无法生成，请重试") from exc
        output = path / "preview.png"
        if (path / "empty").exists():
            raise ValueError("模型中没有可显示的缩景，请检查网格与材质")
        if process.returncode or not output.exists():
            raise PreviewUnavailable("地图缩景渲染失败，请检查服务器 Blender 配置后重试")
        preview = output.read_bytes()
        with Image.open(io.BytesIO(preview)) as image:
            if not image.getchannel("A").getbbox():
                raise ValueError("地图缩景完全透明，请检查模型材质")
        return preview
