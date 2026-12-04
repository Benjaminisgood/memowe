import io
import json
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from zipfile import ZipFile

from django.db import connection, connections
from django.test import Client, TestCase, TransactionTestCase

from .tests import ApiMixin, uid


class ReactionTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.outside = self.api("POST", "spaces", {"name": "其他星球"})["token"]
        self.message_id = uid()
        self.api("POST", "messages", {"id": self.message_id, "text": "下班啦"}, self.at)
        self.route = f"messages/{self.message_id}/reaction"

    def test_partner_reactions_replace_replay_and_cancel_independently(self):
        custom = uid()
        self.api("POST", "stickers", {"id": custom, "caption": "碰杯", "style": "cheer"}, self.bt)
        self.api("PUT", self.route, {"sticker_id": custom}, self.at)
        self.api("PUT", self.route, {"sticker_id": "hug"}, self.bt)
        state = self.snapshot(self.at)
        a, b = (m["id"] for m in state["members"])
        self.assertEqual(state["messages"][0]["reactions"], [
            {"author_id": a, "sticker_id": custom}, {"author_id": b, "sticker_id": "hug"},
        ])
        self.api("PUT", self.route, {"sticker_id": custom}, self.at)
        self.assertEqual(self.snapshot(self.at)["version"], state["version"])
        self.api("PUT", self.route, {"sticker_id": "night"}, self.at)
        self.api("DELETE", self.route, token=self.bt)
        peer = self.snapshot(self.bt)
        self.assertEqual(peer["messages"][0]["reactions"], [{"author_id": a, "sticker_id": "night"}])
        self.api("DELETE", self.route, token=self.bt)
        self.assertEqual(self.snapshot(self.bt)["version"], peer["version"])

    def test_scope_retraction_and_personal_export(self):
        foreign_sticker = uid()
        self.api("POST", "stickers", {"id": foreign_sticker, "caption": "外面的表情", "style": "night"}, self.outside)
        self.api("PUT", self.route, {"sticker_id": foreign_sticker}, self.at, 404)
        self.api("PUT", self.route, {"sticker_id": "cheer"}, self.outside, 404)
        self.api("PUT", self.route, {"sticker_id": "cheer"}, self.at)
        self.api("PUT", self.route, {"sticker_id": "night"}, self.bt)
        archive = self.client.get("/api/export", headers={"Authorization": "Bearer " + self.bt})
        with ZipFile(io.BytesIO(b"".join(archive.streaming_content))) as files:
            manifest = json.loads(files.read("memowe.json"))
        self.assertFalse(manifest["messages"])
        self.assertEqual(manifest["message_reactions"], [
            {"message_id": self.message_id, "author_id": manifest["members"][0]["id"], "sticker_id": "night"},
        ])
        self.api("DELETE", "messages/" + self.message_id, token=self.at)
        self.api("PUT", self.route, {"sticker_id": "hug"}, self.bt, 404)
        self.assertEqual(self.snapshot(self.bt)["messages"][0]["reactions"], [])


class ReactionConcurrencyTests(ApiMixin, TransactionTestCase):
    def test_two_members_can_react_to_the_same_message_together(self):
        if connection.vendor == "sqlite" and "memory" in str(connection.settings_dict["NAME"]):
            self.skipTest("Use a file-backed SQLite database for concurrent writers")
        self.pair()
        message = uid()
        self.api("POST", "messages", {"id": message, "text": "一起出发"}, self.at)
        gate = Barrier(2)

        def react(token):
            try:
                gate.wait(timeout=10)
                return Client().put(f"/api/messages/{message}/reaction", {"sticker_id": "cheer"},
                                    content_type="application/json", headers={"Authorization": "Bearer " + token}).status_code
            finally:
                connections.close_all()

        with ThreadPoolExecutor(max_workers=2) as pool:
            self.assertEqual(list(pool.map(react, (self.at, self.bt))), [200, 200])
        state = self.snapshot(self.at)
        self.assertEqual({r["author_id"] for r in state["messages"][0]["reactions"]}, {m["id"] for m in state["members"]})
