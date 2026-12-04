import hashlib
import io
import json
import struct
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from zipfile import ZipFile

from django.core.files.uploadedfile import SimpleUploadedFile
from django.db import connection, connections
from django.test import Client, SimpleTestCase, TestCase, TransactionTestCase
from django.test.utils import CaptureQueriesContext
from PIL import Image

from . import glb
from .tests import ApiMixin, uid


def triangle(modify=None, image_size=None):
    binary = struct.pack("<9f", 0, 0, 0, 1, 0, 0, 0, 1, 0)
    doc = {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
           "meshes": [{"primitives": [{"attributes": {"POSITION": 0}}]}], "buffers": [{"byteLength": len(binary)}],
           "bufferViews": [{"buffer": 0, "byteLength": len(binary)}],
           "accessors": [{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3",
                          "min": [0, 0, 0], "max": [1, 1, 0]}]}
    if image_size is not None:
        stream = io.BytesIO()
        Image.new("RGB", image_size, "red").save(stream, "PNG")
        png = stream.getvalue()
        doc["bufferViews"].append({"buffer": 0, "byteOffset": len(binary), "byteLength": len(png)})
        binary += png
        doc["buffers"][0]["byteLength"] = len(binary)
        doc["images"] = [{"bufferView": 1, "mimeType": "image/png"}]
        doc["textures"] = [{"source": 0}]
        doc["materials"] = [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}}}]
        doc["meshes"][0]["primitives"][0]["material"] = 0
    if modify:
        modify(doc)
    header = json.dumps(doc).encode()
    header += b" " * (-len(header) % 4)
    binary += bytes(-len(binary) % 4)
    return (struct.pack("<4sIII4s", b"glTF", 2, 28 + len(header) + len(binary), len(header), b"JSON")
            + header + struct.pack("<I4s", len(binary), b"BIN\0") + binary)


def form(data, version):
    return {"file": SimpleUploadedFile("landmark.glb", data, content_type="model/gltf-binary"),
            "expected_version": str(version)}


class GLBValidationTests(SimpleTestCase):
    def test_small_embedded_texture_and_plain_mesh(self):
        glb.validate_glb(triangle())
        glb.validate_glb(triangle(image_size=(8, 8)))

    def test_reject_external_unbounded_or_malformed_models(self):
        candidates = [
            b"not glb", triangle()[:-2], triangle(image_size=(4097, 1)),
            triangle(lambda d: d["buffers"][0].update(uri="https://invalid.example/mesh.bin")),
            triangle(lambda d: d.update(images=[{"uri": "data:image/png;base64,AAAA"}])),
            triangle(lambda d: d["accessors"][0].update(count=999999999)),
            triangle(lambda d: d["bufferViews"][0].update(byteOffset=36)),
            triangle(lambda d: d["nodes"][0].update(children=[0])),
            triangle(lambda d: d.update(animations=[{}])),
            triangle(lambda d: d.update(extensionsRequired=["unknown_texture_codec"])),
        ]
        for i, candidate in enumerate(candidates):
            with self.subTest(i=i), self.assertRaises(ValueError):
                glb.validate_glb(candidate)


class WorldTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.place = {"place": "小面馆", "latitude": 30.2501, "longitude": 120.1512, "kind": "dining"}
        self.outsider = self.api("POST", "spaces", {"name": "其他空间"})["token"]

    def archive(self, token, request_id=None, recovery=None):
        headers = {"Authorization": "Bearer " + token}
        if recovery:
            response = self.client.post("/api/export/personal-recovery", {"recovery": recovery}, content_type="application/json")
        else:
            params = {"scope": "shared", "request_id": request_id} if request_id else {"scope": "personal"}
            response = self.client.get("/api/export", params, headers=headers)
        self.assertEqual(response.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(response.streaming_content))) as archive:
            return json.loads(archive.read("memowe.json")), {n: archive.read(n) for n in archive.namelist() if n.endswith(".glb")}

    def test_old_places_are_unlocated_and_revisits_only_add_memories(self):
        legacy = self.create_activity(places=["小面馆"])
        route = f"activities/{legacy}"
        self.api("POST", route + "/visits", {"place": "小面馆"}, self.at)
        state = self.snapshot(self.at)
        self.assertEqual(state["planet"]["locations"], [])
        self.assertEqual(state["activities"][0]["locations"], {})
        self.api("PUT", route + "/location", self.place, self.bt)
        second = self.create_activity("2026-03-26", places=["小面馆"], location_pins=[{**self.place, "latitude": 30.25011}])
        third = self.create_activity(places=["小面馆"], location_pins=[{**self.place, "longitude": 121.0}])
        state = self.snapshot(self.bt)
        planet = state["planet"]
        self.assertEqual((planet["unlocked_count"], planet["level"], planet["next_threshold"]), (2, 2, 3))
        anchors = [a["locations"]["小面馆"] for a in state["activities"]]
        self.assertEqual(anchors[0], anchors[1])
        self.assertNotEqual(anchors[1], anchors[2])
        row = next(loc for loc in planet["locations"] if loc["id"] == anchors[0])
        self.assertEqual(set(row["memory_activity_ids"]), {legacy, second})
        self.assertEqual(row["first_memory_date"], "2026-03-26")
        self.assertNotIn("visit_count", row)
        self.assertEqual(state["activities"][1]["visits"], [])
        self.api("PATCH", f"activities/{third}", {"status": "cancelled"}, self.at)
        self.assertEqual(self.snapshot(self.at)["planet"]["unlocked_count"], 1)
        self.api("DELETE", route, token=self.at)
        self.assertEqual(self.snapshot(self.bt)["planet"]["locations"][0]["activity_ids"], [second])

    def test_inline_pins_retries_authentication_and_plans(self):
        key = self.create_activity(status="planned", places=["小面馆"], location_pins=[self.place])
        state = self.snapshot(self.at)
        loc = state["planet"]["locations"][0]["id"]
        self.assertFalse(state["planet"]["locations"][0]["unlocked"])
        self.assertEqual(state["planet"]["unlocked_count"], 0)
        route = f"activities/{key}"
        self.api("PUT", route + "/location", self.place, self.outsider, 404)
        self.api("PATCH", route, {"places": ["另一个名字"], "location_pins": [
            {"place": "另一个名字", "location_id": loc}]}, self.at)
        self.api("PATCH", route, {"status": "done"}, self.bt)
        self.assertEqual(self.snapshot(self.bt)["activities"][0]["locations"], {"另一个名字": loc})
        bad = {"id": uid(), "title": "无效新建", "status": "done", "date": "2025-06-01", "places": ["小面馆"],
               "location_pins": [{**self.place, "latitude": 99}]}
        self.api("POST", "activities", bad, self.at, 400)
        self.api("POST", "activities", {**bad, "location_pins": [{"place": "小面馆", "location_id": loc}]}, self.outsider, 404)
        bad["location_pins"] = [self.place, self.place]
        self.api("POST", "activities", bad, self.at, 400)
        self.api("PATCH", route, {"title": "不应保存", "location_pins": [self.place]}, self.bt, 400)
        self.assertEqual([a["title"] for a in self.snapshot(self.at)["activities"]], ["公园散步"])
        self.api("DELETE", route + "/location", {"place": "另一个名字"}, self.at)
        self.api("DELETE", route + "/location", {"place": "另一个名字"}, self.at)
        self.assertEqual(self.snapshot(self.bt)["planet"]["locations"], [])

    def test_two_authored_notes_visibility_export_and_withdrawal(self):
        person = {"name": "阿玥", "role": "朋友"}
        key = self.create_activity(people=[person])
        snapshot = self.snapshot(self.at)
        npc = snapshot["activities"][0]["people"][0]["id"]
        route = f"npcs/{npc}/note"
        self.api("PUT", route, {"text": "喜欢茉莉花茶"}, self.at)
        self.api("PUT", route, {"text": "知道好面馆", "author_id": snapshot["me"]["id"]}, self.bt)
        self.api("PUT", route, {"text": "猜的"}, self.outsider, 404)
        self.assertEqual({n["text"] for n in self.snapshot(self.at)["npc_notes"]}, {"喜欢茉莉花茶", "知道好面馆"})
        self.api("PUT", route, {"text": "喜欢岩茶"}, self.at)
        self.api("DELETE", route, {"author_id": snapshot["me"]["id"]}, self.bt)
        self.assertEqual([n["text"] for n in self.snapshot(self.bt)["npc_notes"]], ["喜欢岩茶"])
        self.api("PUT", route, {"text": "知道好面馆"}, self.bt)
        self.assertEqual([n["text"] for n in self.archive(self.bt)[0]["npc_notes"]], ["知道好面馆"])
        self.api("DELETE", f"activities/{key}", token=self.at)
        self.assertEqual(self.snapshot(self.bt)["npc_notes"], [])
        self.create_activity(people=[person])
        self.assertEqual(self.snapshot(self.at)["npc_notes"], [])
        self.api("POST", "disconnect", token=self.at)
        self.api("PUT", route, {"text": "已解绑"}, self.bt, 401)
        self.assertEqual([n["text"] for n in self.archive(self.at, recovery=self.a["recovery"])[0]["npc_notes"]], ["喜欢岩茶"])

    def test_model_roundtrip_ownership_revisions_exports_and_visibility(self):
        key = self.create_activity(places=["小面馆"], location_pins=[self.place])
        loc = self.snapshot(self.at)["planet"]["locations"][0]["id"]
        path = f"/api/planet/locations/{loc}/model"
        route = path[len("/api/"):]
        original = triangle()
        revised = triangle(image_size=(8, 8))

        def upload(token, buffer, version, status=200):
            res = self.client.post(path, form(buffer, version), headers={"Authorization": "Bearer " + token})
            self.assertEqual(res.status_code, status, res.content)
            return res.json()

        self.api("GET", route, token=self.at, expected=404)
        self.api("GET", route, token=self.outsider, expected=404)
        upload(self.outsider, original, 0, 404)
        upload(self.bt, b"bad", 0, 400)
        created = upload(self.bt, original, 0)
        self.assertEqual(created["model"]["sha256"], hashlib.sha256(original).hexdigest())
        self.assertEqual(upload(self.bt, original, 0), created)
        before = self.snapshot(self.at)["version"]
        self.assertEqual(upload(self.bt, original, 1), created)
        self.assertTrue(self.api("GET", "state?since=" + before, token=self.at)["unchanged"])
        upload(self.at, revised, 1, 403)
        self.api("DELETE", route, {"expected_version": 1}, self.at, 403)
        upload(self.bt, revised, 0, 409)
        saved = upload(self.bt, revised, 1)
        self.assertEqual(saved["model_version"], 2)
        with CaptureQueriesContext(connection) as queries:
            row = self.snapshot(self.at)["planet"]["locations"][0]
        self.assertFalse(any('"core_landmarkmodel"."content"' in q["sql"] for q in queries))
        self.assertEqual(row["model"], saved["model"])
        data = self.client.get(path, headers={"Authorization": "Bearer " + self.at})
        self.assertEqual(data["Content-Type"], "model/gltf-binary")
        self.assertEqual(b"".join(data.streaming_content), revised)
        self.assertEqual(self.archive(self.at)[0]["location_models"], [])
        manifest, binaries = self.archive(self.bt)
        self.assertEqual(list(binaries.values()), [revised])
        self.assertEqual(manifest["location_models"][0]["location_id"], loc)
        request = self.api("POST", "export/requests", token=self.at)["id"]
        self.api("POST", f"export/requests/{request}/approve", token=self.bt)
        self.assertEqual(list(self.archive(self.at, request)[1].values()), [revised])
        self.api("DELETE", route, {"expected_version": 2}, self.bt)
        self.assertEqual(self.api("DELETE", route, {"expected_version": 2}, self.bt), {"model_version": 3, "model": None})
        self.api("GET", f"export?scope=shared&request_id={request}", token=self.at, expected=403)
        upload(self.bt, revised, 1, 409)
        upload(self.at, revised, 3)
        self.api("DELETE", f"activities/{key}", token=self.at)
        self.api("GET", route, token=self.bt, expected=404)
        self.assertEqual(self.archive(self.at)[1], {})


class ConcurrentModelWrites(ApiMixin, TransactionTestCase):
    def test_two_replacements_require_different_revisions(self):
        if connection.vendor == "sqlite" and "memory" in str(connection.settings_dict["NAME"]):
            self.skipTest("Run with a file-backed SQLite test database or PostgreSQL")
        self.pair()
        self.create_activity(places=["面馆"], location_pins=[{"place": "面馆", "latitude": 0, "longitude": 0}])
        loc = self.snapshot(self.at)["planet"]["locations"][0]["id"]
        path = f"/api/planet/locations/{loc}/model"
        headers = {"Authorization": "Bearer " + self.at}
        self.assertEqual(self.client.post(path, form(triangle(), 0), headers=headers).status_code, 200)
        start = Barrier(2)

        def save(size):
            try:
                start.wait(timeout=5)
                return Client().post(path, form(triangle(image_size=size), 1), headers=headers).status_code
            finally:
                connections.close_all()

        with ThreadPoolExecutor(max_workers=2) as workers:
            self.assertEqual(sorted(workers.map(save, ((4, 4), (8, 8)))), [200, 409])
        self.assertEqual(self.snapshot(self.bt)["planet"]["locations"][0]["model_version"], 2)
