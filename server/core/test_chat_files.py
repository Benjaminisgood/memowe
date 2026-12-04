import io
import json
from tempfile import TemporaryDirectory
from urllib.parse import unquote
from zipfile import ZipFile

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase

from artmedia.storage import MAX_BYTES
from .tests import ApiMixin, uid


class ChatFileTests(ApiMixin, TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.enterContext(self.settings(MEMOWE_PRIVATE_ROOT=directory.name))
        self.pair()
        self.file_id = uid()

    def upload(self, name, content, **fields):
        return self.client.post("/api/assets", {
            "id": self.file_id, "kind": "file", "file": SimpleUploadedFile(name, content), **fields,
        }, headers={"Authorization": "Bearer " + self.at})

    def download(self, token):
        return self.client.get("/api/assets/" + self.file_id, headers={"Authorization": "Bearer " + token})

    def test_original_file_travels_only_with_live_messages(self):
        name = "两人旅行计划.xlsx"
        zipped = io.BytesIO()
        with ZipFile(zipped, "w") as book:
            book.writestr("xl/workbook.xml", "<workbook/>")
        contents = zipped.getvalue()
        upload = self.upload(name, contents)
        self.assertEqual(upload.status_code, 201)
        self.assertEqual(self.upload(name, contents).status_code, 200)
        self.assertEqual(self.upload("别的文件.xlsx", contents).status_code, 409)
        self.assertEqual(self.upload(name, b"different").status_code, 409)
        self.assertEqual(self.download(self.bt).status_code, 404)
        outsider = self.api("POST", "spaces", {"name": "第三人"})["token"]
        entry = {"id": uid(), "asset_id": self.file_id, "text": "带上这个表格"}
        self.api("POST", "messages", entry, self.bt, 404)
        self.api("POST", "messages", entry, self.at)
        self.api("POST", "messages", entry, self.at)
        self.api("POST", "messages", {**entry, "asset_id": uid()}, self.at, 409)
        for token in (self.at, self.bt):
            [message] = self.snapshot(token)["messages"]
            self.assertEqual(message["file"], {
                "id": self.file_id, "name": name, "size": len(contents), "mime_type": "application/octet-stream",
            })
            self.assertNotIn("npc_media", message)
            answer = self.download(token)
            self.assertEqual(answer.status_code, 200)
            self.assertEqual(answer["Content-Type"], "application/octet-stream")
            self.assertTrue(answer["Content-Disposition"].startswith("attachment;"))
            self.assertIn(name, unquote(answer["Content-Disposition"]))
            self.assertEqual(b"".join(answer.streaming_content), contents)
        self.assertEqual(self.download(outsider).status_code, 404)
        self.assertFalse(self.snapshot(outsider)["messages"])
        answer = self.client.get("/api/export", headers={"Authorization": "Bearer " + self.at})
        self.assertEqual(answer.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(answer.streaming_content))) as archive:
            [media] = json.loads(archive.read("memowe.json"))["media"]
            self.assertEqual(media["name"], name)
            self.assertTrue(media["path"].endswith(".xlsx"))
            self.assertEqual(archive.read(media["path"]), contents)
            self.assertIn(name, archive.read("回忆.txt").decode())
        self.api("DELETE", "messages/" + entry["id"], token=self.at)
        self.assertEqual(self.download(self.bt).status_code, 404)
        [withdrawn] = self.snapshot(self.bt)["messages"]
        self.assertTrue(withdrawn["withdrawn"])
        self.assertNotIn("file", withdrawn)
        self.api("POST", "disconnect", token=self.bt)
        self.assertEqual(self.download(self.at).status_code, 401)

    def test_upload_limits_and_files_cannot_become_photo_sources(self):
        self.assertEqual(self.upload("empty.txt", b"").status_code, 400)
        self.assertEqual(self.upload("too-large.zip", bytes(MAX_BYTES + 1)).status_code, 413)
        self.assertEqual(self.upload("rows.csv", b"rows", pages="1").status_code, 400)
        self.assertEqual(self.upload("rows.csv", b"rows", visibility="private").status_code, 400)
        path = "文件夹\\两人的文件.tar.gz"
        # Generic files stay opaque even when their bytes resemble another kind of media.
        contents = b"%PDF-unparsed contents"
        response = self.upload(path, contents)
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.json()["name"], "两人的文件.tar.gz")
        activity = self.create_activity()
        self.api("POST", f"activities/{activity}/contributions", {"id": uid(), "asset_id": self.file_id}, self.at, 404)
        self.api("POST", "stickers", {"id": uid(), "caption": "文档", "style": "hug", "asset_id": self.file_id}, self.at, 404)
        self.assertEqual(self.download(self.bt).status_code, 404)
