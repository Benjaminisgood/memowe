import io
import json
from zipfile import ZipFile
from hashlib import sha256
from importlib import import_module
from types import SimpleNamespace
from unittest import skipUnless
from unittest.mock import patch

from django.apps import apps
from django.db import connection
from django.test import TestCase
from django.test.utils import CaptureQueriesContext
from PIL import Image, ImageStat

from .miniature_preview import PreviewUnavailable, blender_binary
from .models import LandmarkMiniature
from .test_world import triangle, form
from .tests import ApiMixin


class LandmarkMiniatureTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.other = self.api("POST", "spaces", {"name": "隔壁"})["token"]
        self.activity = self.create_activity(places=["桥"], location_pins=[{"place": "桥", "latitude": 31, "longitude": 121}])
        self.location_id = self.snapshot(self.at)["planet"]["locations"][0]["id"]
        self.base = f"planet/locations/{self.location_id}"
        self.preview = self.base + "/miniature/preview"
        self.a = triangle()
        self.b = triangle(modify=lambda d: d["nodes"][0].update(translation=[2, 4, 6]))

    def upload(self, slot, data, version, token=None, code=200):
        res = self.client.post(f"/api/{self.base}/{slot}", form(data, version), headers={"Authorization": "Bearer " + (token or self.at)})
        self.assertEqual(res.status_code, code, res.content[:350])
        return res.json()

    def binary(self, route, token=None):
        res = self.client.get("/api/" + route, headers={"Authorization": "Bearer " + (token or self.bt)})
        self.assertEqual(res.status_code, 200)
        return b"".join(res.streaming_content)

    @skipUnless(blender_binary(), "Blender required for real miniature renders")
    def test_map_portrait_is_rendered_from_each_glb_material_onto_transparency(self):
        channel_means = []
        for version, color in enumerate(([1, 0.005, 0.005, 1], [0.005, 0.005, 1, 1])):
            def apply_material(doc):
                doc["materials"] = [{"doubleSided": True, "pbrMetallicRoughness": {
                    "baseColorFactor": color, "metallicFactor": 0, "roughnessFactor": 1}}]
                doc["meshes"][0]["primitives"][0]["material"] = 0
            result = self.upload("miniature", triangle(apply_material), version)["miniature"]
            png = self.binary(self.preview + "?sha256=" + result["sha256"])
            self.assertEqual(sha256(png).hexdigest(), result["preview_sha256"])
            with Image.open(io.BytesIO(png)) as image:
                self.assertEqual((image.mode, image.size), ("RGBA", (256, 256)))
                alpha = image.getchannel("A")
                self.assertEqual(alpha.getpixel((0, 0)), 0)
                painted = alpha.point(lambda value: 255 if value > 250 else 0)
                self.assertIsNotNone(painted.getbbox())
                channel_means.append(ImageStat.Stat(image.convert("RGB"), mask=painted).mean)
        red, blue = channel_means
        self.assertGreater(red[0], red[2] + 30)
        self.assertGreater(blue[2], blue[0] + 30)

    @patch("core.landmark_assets._render", return_value=b"rendered-png")
    def test_independent_assets_versions_owners_and_private_cached_preview(self, render):
        self.upload("model", self.a, 0)
        mini = self.upload("miniature", self.b, 0, self.bt)["miniature"]
        self.upload("miniature", self.b, 0, self.bt)
        self.assertEqual(render.call_count, 1)
        self.assertEqual(mini["preview_sha256"], sha256(b"rendered-png").hexdigest())
        self.assertEqual(mini["preview_size"], len(b"rendered-png"))
        self.assertEqual(self.binary(self.base + "/model"), self.a)
        self.assertEqual(self.binary(self.base + "/miniature"), self.b)
        self.assertEqual(self.binary(self.preview + "?sha256=" + mini["sha256"]), b"rendered-png")
        self.api("GET", self.preview + "?sha256=" + sha256(self.a).hexdigest(), token=self.bt, expected=404)
        self.api("GET", self.preview, token=self.other, expected=404)
        self.api("GET", self.preview, expected=401)
        self.upload("miniature", self.a, 1, self.at, 403)
        self.upload("miniature", self.a, 0, self.bt, 409)
        self.assertEqual(render.call_count, 1)
        with CaptureQueriesContext(connection) as reads:
            current = self.snapshot(self.at)["planet"]["locations"][0]
        self.assertEqual(current["miniature"], mini)
        self.assertFalse(any('"core_landmarkminiature"."content"' in r["sql"] or
                             '"core_landmarkminiature"."preview"' in r["sql"] for r in reads))
        self.api("DELETE", self.base + "/miniature", {"expected_version": 1}, self.bt)
        self.api("GET", self.preview, token=self.at, expected=404)
        self.assertEqual(self.binary(self.base + "/model"), self.a)
        only_room = self.snapshot(self.bt)["planet"]["locations"][0]
        self.assertEqual((only_room["model_version"], only_room["miniature_version"]), (1, 2))
        self.assertIsNone(only_room["miniature"])

    @patch("core.landmark_assets._render", return_value=b"rendered")
    def test_archives_preserve_separate_originals_and_ownership(self, _):
        self.upload("model", self.a, 0)
        self.upload("miniature", self.b, 0, self.bt)

        def export(token, query):
            res = self.client.get("/api/export?" + query, headers={"Authorization": "Bearer " + token})
            self.assertEqual(res.status_code, 200)
            with ZipFile(io.BytesIO(b"".join(res.streaming_content))) as archive:
                manifest = json.loads(archive.read("memowe.json"))
                return {slot: [archive.read(row["path"]) for row in manifest[slot]] for slot in
                        ["location_models", "location_miniatures"]}

        self.assertEqual(export(self.at, "scope=personal"), {"location_models": [self.a], "location_miniatures": []})
        self.assertEqual(export(self.bt, "scope=personal"), {"location_models": [], "location_miniatures": [self.b]})
        key = self.api("POST", "export/requests", token=self.at)["id"]
        self.api("POST", f"export/requests/{key}/approve", token=self.bt)
        self.assertEqual(export(self.at, f"scope=shared&request_id={key}"),
                         {"location_models": [self.a], "location_miniatures": [self.b]})

    @patch("core.landmark_assets._render", return_value=b"existing-map-view")
    def test_upgrade_retains_old_map_model_then_lazily_previews_it_once(self, render):
        self.upload("model", self.a, 0)
        migration = import_module("core.migrations.0024_landmark_miniature")
        migration.carry_over_street_models(apps, SimpleNamespace(connection=connection))
        self.assertEqual(render.call_count, 0)
        self.upload("model", self.b, 1)
        self.assertEqual(self.binary(self.base + "/miniature"), self.a)
        self.assertEqual(self.binary(self.preview), b"existing-map-view")
        self.assertEqual(self.binary(self.preview), b"existing-map-view")
        self.assertEqual(render.call_count, 1)
        self.api("DELETE", self.base + "/model", {"expected_version": 2}, self.at)
        self.assertEqual(self.binary(self.base + "/miniature"), self.a)
        self.api("DELETE", f"activities/{self.activity}", token=self.at)
        self.api("GET", self.preview, token=self.bt, expected=404)
        self.assertFalse(LandmarkMiniature.objects.exists())

    def test_failed_render_preserves_original_model_and_preview(self):
        with patch("core.miniature_preview.render_preview", return_value=b"original"):
            self.upload("miniature", self.a, 0)
        for unavailable, status in [(PreviewUnavailable(), 503), (ValueError("模型没有可见网格"), 422)]:
            with patch("core.miniature_preview.render_preview", side_effect=unavailable):
                self.upload("miniature", self.b, 1, code=status)
            self.assertEqual(self.binary(self.base + "/miniature"), self.a)
            self.assertEqual(self.binary(self.preview), b"original")
            self.assertEqual(self.snapshot(self.bt)["planet"]["locations"][0]["miniature_version"], 1)

    def test_concurrent_replace_during_render_is_rechecked_before_commit(self):
        def replace_during_render(_content):
            with patch("core.landmark_assets._render", return_value=b"other-preview"):
                self.upload("miniature", self.b, 0, self.bt)
            return b"obsolete"
        with patch("core.landmark_assets._render", side_effect=replace_during_render):
            self.upload("miniature", self.a, 0, self.at, 403)
        self.assertEqual(self.binary(self.base + "/miniature"), self.b)
        self.assertEqual(self.binary(self.preview), b"other-preview")

