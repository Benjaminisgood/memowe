import io
import json
from unittest.mock import patch
from zipfile import ZipFile

from django.test import TestCase

from .models import Activity, PrivateJournal
from .tests import ApiMixin, uid


class JournalTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.outside = self.api("POST", "spaces", {"name": "其他空间"})["token"]
        self.fields = {"id": uid(), "title": "只有我知道的草稿", "body": "  秘密正文\n\n第二段",
                       "date": "2026-12-03", "places": ["独自记录的地点"], "people": [{"name": "秘密笔名"}]}
        self.private = "private-journals"
        self.detail = self.private + "/" + self.fields["id"]

    def archive(self, token, query=""):
        response = self.client.get("/api/export" + query, headers={"Authorization": "Bearer " + token})
        self.assertEqual(response.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(response.streaming_content))) as data:
            return json.loads(data.read("memowe.json")), data.read("回忆.txt").decode()

    def test_private_data_has_no_shared_side_effects_or_other_reader(self):
        before = self.snapshot(self.bt)
        with patch("core.api.notify") as notify:
            entry = self.api("POST", self.private, self.fields, self.at)
            notify.assert_not_called()
        self.assertEqual(entry["body"], self.fields["body"])
        self.assertEqual(entry["visibility"], "private")
        self.assertEqual(self.api("GET", self.private, token=self.at)["entries"], [entry])
        self.assertEqual(self.api("GET", self.detail, token=self.at), entry)
        self.assertEqual(before, self.snapshot(self.bt))
        self.assertNotIn(entry["title"], json.dumps(self.snapshot(self.at), ensure_ascii=False))
        self.api("GET", self.private, expected=401)
        for token in (self.bt, self.outside):
            self.assertEqual(self.api("GET", self.private, token=token)["entries"], [])
            self.api("GET", self.detail, token=token, expected=404)
            self.api("PATCH", self.detail, {"body": "试图更改"}, token, 404)
            self.api("DELETE", self.detail, token=token, expected=404)
        self.api("POST", "messages", {"id": uid(), "activity_id": entry["id"]}, self.at, 404)
        self.api("PATCH", "activities/" + entry["id"], {"body": "借共享接口"}, self.at, 404)
        for token in (self.at, self.bt):
            for keyword in ("秘密正文", "秘密笔名", "独自记录的地点"):
                self.assertEqual(self.api("POST", "chat/memories/search", {"question": keyword}, token)["sources"], [])

    def test_private_retry_revision_and_deletion(self):
        initial = self.api("POST", self.private, self.fields, self.at)
        self.assertEqual(self.api("POST", self.private, self.fields, self.at), initial)
        self.api("PATCH", self.detail, {"people": [{}]}, self.at, 400)
        update = {"body": "新的秘密", "people": [{"name": "新的署名", "role": "同行"}], "revision": initial["revision"]}
        fresh = self.api("PATCH", self.detail, update, self.at)
        self.assertEqual(fresh["people"], [{"name": "新的署名"}])
        self.assertGreater(fresh["revision"], initial["revision"])
        self.assertEqual(self.api("PATCH", self.detail, update, self.at), fresh)
        self.api("PATCH", self.detail, {**update, "body": "已过期"}, self.at, 409)
        self.api("POST", self.private, self.fields, self.at, 409)
        # The same client-generated UUID is scoped to the author even in the same space.
        other = self.api("POST", self.private, {**self.fields, "body": "另一篇"}, self.bt)
        self.assertNotEqual(fresh["author_id"], other["author_id"])
        self.api("DELETE", self.detail, token=self.at)
        self.api("DELETE", self.detail, token=self.at)
        self.api("GET", self.detail, token=self.at, expected=404)
        self.api("POST", self.private, self.fields, self.at, 409)
        self.assertEqual(self.api("GET", self.detail, token=self.bt), other)
        self.assertEqual(self.api("GET", self.private, token=self.at)["entries"], [])
        deleted = PrivateJournal.objects.get(author_id=initial["author_id"], key=initial["id"])
        self.assertEqual((deleted.title, deleted.body, deleted.date, deleted.places, deleted.people), ("", "", None, [], []))

    def test_body_and_name_only_people_in_shared_search_and_authored_exports(self):
        entry = self.api("POST", self.private, self.fields, self.at)
        shared = {"id": uid(), "title": "一件小事", "body": "风把咖啡吹凉了。\n我等到了末班车。",
                  "people": [{"name": "阿元"}], "date": "2026-12-03", "status": "journal"}
        self.api("POST", "activities", {**shared, "visibility": "private"}, self.at, 400)
        self.assertFalse(Activity.objects.filter(id=shared["id"]).exists())
        self.api("POST", "activities", shared, self.at)
        route = "activities/" + shared["id"]
        self.api("PATCH", route, {"title": "小事", "people": [{"name": "小北"}]}, self.at)
        self.api("PATCH", route, {"people": [{}]}, self.at, 400)
        doc = self.snapshot(self.bt)["activities"][0]
        self.assertEqual(doc["body"], shared["body"])
        self.assertEqual(doc["people"][0]["name"], "小北")
        self.assertEqual(doc["people"][0]["role"], "")
        recall = self.api("POST", "chat/memories/search", {"question": "末班车"}, self.bt)
        self.assertIn("末班车", recall["sources"][0]["excerpt"])
        personal, text = self.archive(self.at)
        self.assertEqual(personal["private_journals"], [entry])
        self.assertIn(self.fields["body"], text)
        self.assertIn(shared["body"], text)
        peer, peer_text = self.archive(self.bt)
        self.assertEqual(peer["private_journals"], [])
        key = self.api("POST", "export/requests", token=self.at)["id"]
        self.api("POST", f"export/requests/{key}/approve", token=self.bt)
        # A private write cannot invalidate an approved shared export or notify a peer that anything changed.
        self.api("PATCH", self.detail, {"body": "另一个秘密"}, self.at)
        shared_archive, shared_text = self.archive(self.at, "?scope=shared&request_id=" + key)
        self.assertNotIn("private_journals", shared_archive)
        self.assertEqual(shared_archive["activities"][0]["body"], shared["body"])
        self.assertIn(shared["body"], shared_text)
        for data in (peer, peer_text, shared_archive, shared_text):
            content = json.dumps(data, ensure_ascii=False)
            for secret in (self.fields["id"], self.fields["title"], "秘密正文", "另一个秘密", "秘密笔名", "独自记录的地点"):
                self.assertNotIn(secret, content)
