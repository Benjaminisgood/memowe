import io
import json
import tempfile
from zipfile import ZipFile

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from PIL import Image

from .models import Message, NpcChatAttachment
from .tests import ApiMixin, uid
from .test_world import triangle


class NpcMediaTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()

    def upload_model(self, key, content, **fields):
        return self.client.post("/api/messages", {
            "id": key, "file": SimpleUploadedFile("相机.glb", content), **fields,
        }, headers={"Authorization": "Bearer " + self.at})

    def fetch(self, path, token):
        return self.client.get(path, headers={"Authorization": "Bearer " + token})

    def test_model_message_replay_export_and_retraction(self):
        key, data = uid(), triangle()
        other = self.api("POST", "spaces", {"name": "另一个星球"})["token"]
        for _ in range(2):
            response = self.upload_model(key, data)
            self.assertEqual(response.status_code, 200, response.content)
        self.assertEqual(NpcChatAttachment.objects.count(), 1)
        meta = self.snapshot(self.bt)["messages"][0]["npc_media"]
        self.assertEqual((meta["id"], meta["kind"], meta["name"]), (key, "model", "相机.glb"))
        self.assertEqual(b"".join(self.fetch(meta["url"], self.bt).streaming_content), data)
        self.assertEqual(self.fetch(meta["url"], other).status_code, 404)
        self.assertEqual(self.upload_model(key, triangle(image_size=(2, 2))).status_code, 409)
        for who in (self.at, self.bt):
            response = self.fetch("/api/export?scope=personal", who)
            with ZipFile(io.BytesIO(b"".join(response.streaming_content))) as archive:
                rows = json.loads(archive.read("memowe.json"))["chat_models"]
                if who == self.at:
                    self.assertEqual(archive.read(rows[0]["path"]), data)
                else:
                    self.assertEqual(rows, [])
        self.api("DELETE", "messages/" + key, token=self.at)
        self.assertEqual(self.upload_model(key, data).status_code, 200)
        self.assertFalse(NpcChatAttachment.objects.exists())
        self.assertNotIn("npc_media", self.snapshot(self.bt)["messages"][0])
        self.assertEqual(self.fetch(meta["url"], self.bt).status_code, 404)

    def test_invalid_model_or_missing_reply_rolls_back_message_and_turn(self):
        key = uid()
        self.assertEqual(self.upload_model(key, b"broken", text="@AI 收进相机卡").status_code, 400)
        self.assertEqual(self.upload_model(key, triangle(), text="@AI 收进相机卡", reply_id=uid()).status_code, 404)
        self.assertFalse(Message.objects.exists())
        self.assertFalse(NpcChatAttachment.objects.exists())

    def test_only_shared_chat_photo_can_be_read_from_its_message(self):
        with tempfile.TemporaryDirectory() as directory, self.settings(MEMOWE_PRIVATE_ROOT=directory):
            buf = io.BytesIO()
            Image.new("RGB", (2, 2), "gold").save(buf, "PNG")
            def upload(visibility):
                res = self.client.post("/api/assets", {"kind": "photo", "visibility": visibility,
                    "file": SimpleUploadedFile("黄铜相机.png", buf.getvalue(), "image/png")},
                    headers={"Authorization": "Bearer " + self.at})
                self.assertEqual(res.status_code, 201, res.content)
                return res.json()["id"]
            private, shared = upload("private"), upload("shared")
            key = uid()
            self.api("POST", "messages", {"id": key, "asset_id": private}, self.at, 404)
            self.api("POST", "messages", {"id": key, "asset_id": shared}, self.at)
            meta = self.snapshot(self.bt)["messages"][0]["npc_media"]
            self.assertEqual((meta["kind"], meta["id"]), ("photo", key))
            image = Image.open(io.BytesIO(b"".join(self.fetch(meta["url"], self.bt).streaming_content)))
            self.assertEqual(image.size, (2, 2))
            self.api("DELETE", "assets/" + shared, token=self.at)
            self.assertEqual(self.fetch(meta["url"], self.bt).status_code, 404)
            self.assertFalse(NpcChatAttachment.objects.exists())
