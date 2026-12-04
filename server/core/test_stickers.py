import io
import json
import tempfile
from zipfile import ZipFile

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from PIL import Image

from .tests import ApiMixin, uid


class ChatStickerTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.outside = self.api("POST", "spaces", {"name": "其他居民"})["token"]

    def test_presets_custom_stickers_replay_and_withdrawal(self):
        initial = self.snapshot(self.at)
        self.assertEqual([s["id"] for s in initial["stickers"]], ["hug", "night", "cheer"])
        self.api("POST", "messages", {"id": uid(), "sticker_id": "hug"}, self.bt)
        sticker = {"id": uid(), "style": "night", "caption": "月亮给我们留灯"}
        self.api("POST", "stickers", sticker, self.at)
        snapshot = self.snapshot(self.bt)
        self.assertEqual(snapshot["stickers"][-1]["caption"], sticker["caption"])
        self.assertEqual(snapshot["stickers"][-1]["author_id"], initial["me"]["id"])
        self.api("POST", "stickers", sticker, self.at)
        self.assertEqual(self.snapshot(self.bt)["version"], snapshot["version"])
        self.api("POST", "stickers", {**sticker, "style": "hug"}, self.at, 409)
        self.api("POST", "stickers", sticker, self.bt, 409)
        self.api("POST", "stickers", {**sticker, "style": "other"}, self.at, 400)
        self.api("POST", "stickers", {**sticker, "caption": " "}, self.at, 400)
        self.api("POST", "messages", {"id": uid(), "sticker_id": "bad"}, self.at, 404)
        pair_message = {"id": uid(), "sticker_id": sticker["id"], "reply_id": snapshot["messages"][0]["id"]}
        self.api("POST", "messages", pair_message, self.bt)
        self.api("POST", "messages", pair_message, self.bt)
        other_view = self.snapshot(self.at)["messages"]
        self.assertEqual([m["sticker_id"] for m in other_view], ["hug", sticker["id"]])
        self.assertEqual(other_view[-1]["reply_id"], pair_message["reply_id"])
        self.api("POST", "messages", {"id": uid(), "sticker_id": sticker["id"]}, self.outside, 404)
        self.assertNotIn(sticker["id"], [s["id"] for s in self.snapshot(self.outside)["stickers"]])
        route = "messages/" + pair_message["id"]
        self.api("DELETE", route, token=self.at, expected=403)
        self.api("DELETE", route, token=self.bt)
        withdrawn = self.snapshot(self.at)["messages"][-1]
        self.assertTrue(withdrawn["withdrawn"])
        self.assertFalse(withdrawn["sticker_id"])

    def test_photo_sticker_respects_asset_sharing_and_removal(self):
        def upload(visibility):
            stream = io.BytesIO()
            Image.new("RGBA", (3, 3)).save(stream, "PNG")
            photo = SimpleUploadedFile("自拍.png", stream.getvalue(), "image/png")
            response = self.client.post("/api/assets", {"file": photo, "kind": "photo", "visibility": visibility},
                                        headers={"Authorization": "Bearer " + self.at})
            self.assertEqual(response.status_code, 201)
            return response.json()["id"]

        def download(asset_id, token):
            response = self.client.get("/api/assets/" + asset_id, headers={"Authorization": "Bearer " + token})
            if response.streaming:
                self.assertTrue(b"".join(response.streaming_content))
            return response.status_code

        with tempfile.TemporaryDirectory() as media, self.settings(MEDIA_ROOT=media):
            photo, private = upload("shared"), upload("private")
            sticker = {"id": uid(), "style": "cheer", "caption": "加油呀", "asset_id": photo}
            self.assertEqual(download(photo, self.bt), 404)
            self.api("POST", "stickers", {**sticker, "asset_id": private}, self.at, 404)
            self.api("POST", "stickers", sticker, self.bt, 404)
            self.api("POST", "stickers", sticker, self.outside, 404)
            self.api("POST", "stickers", sticker, self.at)
            self.assertEqual(download(photo, self.bt), 200)
            self.assertEqual(download(photo, self.outside), 404)
            self.api("POST", "messages", {"id": uid(), "sticker_id": sticker["id"]}, self.bt)
            personal = self.client.get("/api/export", headers={"Authorization": "Bearer " + self.bt})
            with ZipFile(io.BytesIO(b"".join(personal.streaming_content))) as archive:
                manifest = json.loads(archive.read("memowe.json"))
                self.assertFalse(manifest["media"])
                self.assertNotIn(sticker["id"], [s["id"] for s in manifest["stickers"]])
            consent = self.api("POST", "export/requests", token=self.bt)["id"]
            self.api("POST", f"export/requests/{consent}/approve", token=self.at)
            shared = self.client.get("/api/export", {"scope": "shared", "request_id": consent},
                                     headers={"Authorization": "Bearer " + self.bt})
            with ZipFile(io.BytesIO(b"".join(shared.streaming_content))) as archive:
                manifest = json.loads(archive.read("memowe.json"))
                self.assertEqual([asset["id"] for asset in manifest["media"]], [photo])
                self.assertIn(sticker["caption"], archive.read("回忆.txt").decode())
            self.api("DELETE", "assets/" + photo, token=self.at)
            self.assertIsNone(self.snapshot(self.bt)["stickers"][-1]["asset_id"])
            self.assertEqual(download(photo, self.bt), 404)
