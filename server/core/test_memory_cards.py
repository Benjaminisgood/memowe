import json
from concurrent.futures import ThreadPoolExecutor
from importlib import import_module
from io import BytesIO
from threading import Barrier
from types import SimpleNamespace
from unittest.mock import patch
from zipfile import ZipFile

from django.apps import apps
from django.db import connection, connections
from django.test import Client, TestCase, TransactionTestCase

from .memory_cards import archive
from .models import ChatMemoryCard, Contribution, Member
from .tests import ApiMixin, uid


class MemoryCardTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.outside = self.api("POST", "spaces", {"name": "其他空间"})["token"]
        self.key = uid()
        self.route = "chat/memory-cards"
        self.base = f"{self.route}/{self.key}"
        self.fields = {"id": self.key, "prompt": "雨停的时候，你看见了什么？", "date": "2026-05-04"}
        self.api("POST", self.route, self.fields, self.at)

    def card(self, token):
        return next(m["memory_card"] for m in self.snapshot(token)["messages"] if m["id"] == self.key)

    def answer(self, token, text, expected=200):
        return self.api("POST", self.base + "/answer", {"text": text}, token, expected)

    def test_reveal_requires_both_and_save_preserves_two_signed_originals(self):
        a, b = self.snapshot(self.at)["me"]["id"], self.snapshot(self.bt)["me"]["id"]
        version = self.snapshot(self.at)["version"]
        self.api("POST", self.route, self.fields, self.at)
        self.assertEqual(self.snapshot(self.at)["version"], version)
        self.answer(self.at, "   ", 400)
        self.answer(self.at, "你在雨后转了一个圈。")
        version = self.snapshot(self.at)["version"]
        self.answer(self.at, "你在雨后转了一个圈。")
        self.assertEqual(self.snapshot(self.at)["version"], version)
        self.answer(self.at, "偷换我的答案", 409)
        self.assertEqual(self.card(self.bt)["answers"], [])
        self.assertEqual(self.card(self.bt)["count"], 1)
        self.assertNotIn("转了一个圈", json.dumps(self.snapshot(self.bt), ensure_ascii=False))
        member = Member.objects.get(pk=b)
        self.assertEqual(archive(member, True), [])
        self.assertEqual(archive(member, False)[0]["answers"], [])
        self.api("POST", self.base + "/collect", {"title": "午后的雨"}, self.bt, 409)
        with patch("core.chat_agent.call_function") as provider:
            self.api("POST", self.base + "/title", {}, self.bt, 410)
            provider.assert_not_called()
        self.answer(self.bt, "  我记得那把伞。 ")
        expected = [{"author_id": a, "text": "你在雨后转了一个圈。"}, {"author_id": b, "text": "  我记得那把伞。 "}]
        self.assertCountEqual(self.card(self.bt)["answers"], expected)
        self.assertEqual(archive(member, True)[0]["answers"], expected[1:])
        with patch("core.chat_agent.call_function") as provider:
            self.api("POST", self.base + "/title", {}, self.bt, 410)
            provider.assert_not_called()
        self.assertEqual(self.snapshot(self.at)["activities"], [])
        saved = self.api("POST", self.base + "/collect", {"title": "自己写的标题"}, self.bt)
        self.assertEqual(self.api("POST", self.base + "/collect", {"title": "另一个标题"}, self.at), saved)
        journal, = self.snapshot(self.at)["activities"]
        self.assertEqual((journal["id"], journal["title"], journal["status"], journal["date"]),
                         (saved["id"], "自己写的标题", "journal", "2026-05-04"))
        self.assertCountEqual([{"author_id": c["author_id"], "text": c["text"]} for c in journal["contributions"]], expected)
        self.api("DELETE", f"activities/{saved['id']}", token=self.bt)
        self.assertTrue(self.card(self.at)["journal_withdrawn"])
        self.api("POST", self.base + "/collect", {"title": "不能复活"}, self.at, 409)
        self.api("DELETE", self.base + "/answer", token=self.at)
        self.assertEqual(self.card(self.bt)["answers"], expected[1:])
        self.assertTrue(Contribution.objects.get(memory_card_id=self.key, author_id=a).withdrawn)
        self.answer(self.at, "你在雨后转了一个圈。", 409)

    def test_outside_members_and_withdrawn_cards_are_excluded(self):
        self.answer(self.outside, "不能进入", 404)
        self.api("POST", self.base + "/collect", {"title": "不能收藏"}, self.outside, 404)
        self.api("POST", self.base + "/title", {}, self.outside, 410)
        self.answer(self.at, "我的回答")
        self.answer(self.bt, "对方的一句")
        self.api("DELETE", "messages/" + self.key, token=self.at)
        self.answer(self.bt, "不能再写", 404)
        self.api("POST", self.route, self.fields, self.at, 409)
        self.assertTrue(self.snapshot(self.bt)["messages"][0]["withdrawn"])
        self.assertNotIn("memory_card", self.snapshot(self.bt)["messages"][0])

    def test_collected_sentence_has_one_withdrawable_copy_across_journal_card_and_exports(self):
        a, b = self.snapshot(self.at)["me"]["id"], self.snapshot(self.bt)["me"]["id"]
        left, right = "我记得红风筝", "我记得白衬衫"
        self.answer(self.at, left)
        self.answer(self.bt, right)
        saved = self.api("POST", self.base + "/collect", {"title": "晴天"}, self.bt)
        path = f"activities/{saved['id']}/contributions"
        generated = {str(c.author_id): str(c.pk) for c in Contribution.objects.filter(memory_card_id=self.key)}
        self.assertEqual(ChatMemoryCard.objects.get(pk=self.key).answers, {})
        duplicate = uid()
        self.api("POST", path, {"id": duplicate, "text": right}, self.bt)
        self.api("DELETE", f"{path}/{duplicate}", token=self.bt)
        self.assertEqual(self.card(self.at)["count"], 2)
        self.api("POST", path, {"id": uid(), "text": "对方后来追加的独立回应"}, self.bt)
        self.api("DELETE", f"{path}/{generated[b]}", token=self.at, expected=403)
        self.api("DELETE", self.base + "/answer", token=self.outside, expected=404)
        self.api("DELETE", f"{path}/{generated[b]}", token=self.bt)
        for token in (self.at, self.bt):
            self.assertEqual(self.card(token)["answers"], [{"author_id": a, "text": left}])
            entries = self.snapshot(token)["activities"][0]["contributions"]
            self.assertCountEqual([entry["text"] for entry in entries], [left, "对方后来追加的独立回应"])

        approved = self.api("POST", "export/requests", token=self.at)["id"]
        self.api("POST", f"export/requests/{approved}/approve", token=self.bt)
        shared_url = f"/api/export?scope=shared&request_id={approved}"
        for url, token in [(shared_url, self.at), ("/api/export", self.bt)]:
            response = self.client.get(url, headers={"Authorization": f"Bearer {token}"})
            self.assertEqual(response.status_code, 200)
            with ZipFile(BytesIO(b"".join(response.streaming_content))) as zipped:
                manifest = zipped.read("memowe.json").decode()
                self.assertNotIn(right, manifest)
                self.assertNotIn(right, zipped.read("回忆.txt").decode())
                self.assertIn("对方后来追加的独立回应", manifest)
        self.answer(self.bt, right, 409)
        self.answer(self.bt, "换一句话", 409)
        self.assertEqual(self.api("POST", self.base + "/collect", {"title": "重试"}, self.bt), saved)
        own_duplicate = uid()
        self.api("POST", path, {"id": own_duplicate, "text": left}, self.at)
        self.api("DELETE", self.base + "/answer", token=self.at)
        version = self.snapshot(self.at)["version"]
        self.api("DELETE", self.base + "/answer", token=self.at)
        self.assertEqual(self.snapshot(self.at)["version"], version)
        self.assertEqual(self.card(self.bt)["answers"], [])
        self.assertEqual(Contribution.objects.get(pk=generated[a]).text, "")
        self.assertFalse(Contribution.objects.get(pk=own_duplicate).withdrawn)
        self.assertCountEqual([c["text"] for c in self.snapshot(self.at)["activities"][0]["contributions"]],
                              ["对方后来追加的独立回应", left])
        self.api("GET", shared_url.removeprefix("/api/"), token=self.at, expected=403)

    def test_uncollected_withdrawal_seals_other_line_until_both_contribute_again(self):
        self.answer(self.at, "留下的原话")
        self.answer(self.bt, "后来收回")
        self.api("DELETE", self.base + "/answer", token=self.bt)
        self.assertEqual(self.card(self.bt)["answers"], [])
        self.assertEqual(self.card(self.at)["answers"][0]["text"], "留下的原话")
        self.answer(self.bt, "这次想起的另一幕")
        self.assertCountEqual([line["text"] for line in self.card(self.bt)["answers"]], ["留下的原话", "这次想起的另一幕"])

    def test_legacy_collected_lines_backfill_without_restoring_a_withdrawn_quote(self):
        self.answer(self.at, "作者的原话")
        self.answer(self.bt, "另一份回忆")
        legacy = ChatMemoryCard.objects.get(pk=self.key).answers
        journal = self.api("POST", self.base + "/collect", {"title": "旧收藏"}, self.bt)["id"]
        path = f"activities/{journal}/contributions"
        authored = Contribution.objects.get(memory_card_id=self.key, text="作者的原话")
        Contribution.objects.filter(memory_card_id=self.key).update(memory_card=None)
        ChatMemoryCard.objects.filter(pk=self.key).update(answers=legacy)
        self.api("DELETE", f"{path}/{authored.pk}", token=self.at)
        separate = uid()
        self.api("POST", path, {"id": separate, "text": "作者的原话"}, self.at)
        migration = import_module("core.migrations.0017_memory_card_authorship")
        version = self.snapshot(self.at)["version"]
        migration.link_journal_lines(apps, SimpleNamespace(connection=connection))
        self.assertNotEqual(self.snapshot(self.at)["version"], version)
        self.assertEqual([line["text"] for line in self.card(self.at)["answers"]], ["另一份回忆"])
        self.assertEqual(Contribution.objects.get(pk=separate).memory_card_id, None)
        self.api("DELETE", self.base + "/answer", token=self.at)
        self.assertFalse(Contribution.objects.get(pk=separate).withdrawn)
        migration.restore_card_lines(apps, SimpleNamespace(connection=connection))
        self.assertEqual(list(ChatMemoryCard.objects.get(pk=self.key).answers.values()), ["另一份回忆"])

    def test_finished_appointment_posts_one_card_and_reuses_manual_entry(self):
        outing = self.create_activity(status="planned")
        path = f"activities/{outing}"
        self.api("PATCH", path, {"status": "done"}, self.bt)
        self.api("PATCH", path, {"status": "done"}, self.bt)
        body = {"id": uid(), "activity_id": outing, "date": "2026-09-20"}
        result = self.api("POST", self.route, body, self.at)
        self.assertEqual(ChatMemoryCard.objects.filter(activity_id=outing).count(), 1)
        self.key = result["id"]
        self.assertEqual(self.card(self.at)["activity_title"], "公园散步")
        self.assertEqual(self.card(self.at)["date"], "2026-05-01")
        self.api("DELETE", f"messages/{self.key}", token=self.bt)
        self.api("PATCH", path, {"status": "planned"}, self.bt)
        self.api("PATCH", path, {"status": "done"}, self.bt)
        self.assertEqual(ChatMemoryCard.objects.filter(activity_id=outing).count(), 1)
        self.api("POST", self.route, {**body, "id": uid()}, self.outside, 404)


class SimultaneousMemories(ApiMixin, TransactionTestCase):
    def test_both_answers_arrive_and_two_saves_create_one_journal(self):
        if connection.vendor == "sqlite" and connection.creation.is_in_memory_db(connection.settings_dict["NAME"]):
            self.skipTest("SQLite concurrent writes require MEMOWE_SQLITE_TEST_PATH")
        self.pair()
        key = uid()
        self.api("POST", "chat/memory-cards", {"id": key, "date": "2026-05-04"}, self.at)

        def together(action, fields):
            gate = Barrier(2)
            def post(index):
                try:
                    gate.wait(timeout=8)
                    token = (self.at, self.bt)[index]
                    response = Client().post(f"/api/chat/memory-cards/{key}/{action}", fields[index],
                                             content_type="application/json", headers={"Authorization": "Bearer " + token})
                    self.assertEqual(response.status_code, 200)
                    return response.json()
                finally:
                    connections.close_all()
            with ThreadPoolExecutor(max_workers=2) as pool:
                return list(pool.map(post, range(2)))

        together("answer", [{"text": "风停了"}, {"text": "风筝终于飞起来"}])
        left, right = together("collect", [{"title": "风筝"}, {"title": "那天"}])
        self.assertEqual(left, right)
        journal, = self.snapshot(self.bt)["activities"]
        self.assertCountEqual([c["text"] for c in journal["contributions"]], ["风停了", "风筝终于飞起来"])
