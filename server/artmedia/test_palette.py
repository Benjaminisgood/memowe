import io
from tempfile import TemporaryDirectory
from unittest.mock import patch
from uuid import uuid4

from django.test import TestCase
from PIL import Image, ImageDraw

from .models import ArtTask
from .palette import outfit_colors, resident_palettes
from .services import list_art
from .storage import prepare, save_prepared, storage


def portrait():
    image = Image.new("RGB", (72, 72), "#44803d")
    paint = ImageDraw.Draw(image)
    paint.ellipse((20, 8, 53, 47), fill="#e6ad8b")
    paint.rectangle((15, 47, 56, 64), fill="#236d94")
    paint.rectangle((30, 47, 36, 64), fill="#a43563")
    paint.rectangle((12, 55, 21, 60), fill="#e6ad8b")
    paint.rectangle((48, 56, 57, 61), fill="#ffffff")
    paint.rectangle((16, 63, 20, 68), fill="#141414")
    stream = io.BytesIO()
    image.save(stream, "PNG")
    return stream.getvalue()


class OutfitPaletteTests(TestCase):
    def test_clothes_skip_skin_background_and_neutral_highlights(self):
        self.assertEqual(outfit_colors(io.BytesIO(portrait())), ["#236d94", "#a43563"])
        stream = io.BytesIO()
        Image.new("RGBA", (72, 72), (105, 175, 40, 0)).save(stream, "PNG")
        stream.seek(0)
        self.assertEqual(outfit_colors(stream), [])

    def test_cache_tracks_active_workspace_asset_and_preserves_original(self):
        with TemporaryDirectory() as directory, self.settings(MEMOWE_PRIVATE_ROOT=directory):
            workspace, member = uuid4(), str(uuid4())
            art = save_prepared(workspace, "", "art", "generated", "resident", prepare(portrait(), "art"))
            task = ArtTask.objects.create(workspace_id=workspace, subject_id=member, kind="resident",
                                          status="ready", result=art, available_at="2026-01-01T00:00:00Z")
            rows = list_art(workspace)
            with storage().open(art.file_name, "rb") as f:
                before = f.read()
            self.assertEqual(resident_palettes(workspace, rows)[member], ["#236d94", "#a43563"])
            with patch("artmedia.palette.outfit_colors", side_effect=AssertionError("cached image decoded twice")):
                self.assertEqual(resident_palettes(workspace, rows)[member], ["#236d94", "#a43563"])
                self.assertEqual(resident_palettes(uuid4(), rows)[member], [])
            with storage().open(art.file_name, "rb") as f:
                self.assertEqual(f.read(), before)
            task.active = False
            task.save()
            self.assertEqual(resident_palettes(workspace, list_art(workspace)), {})
