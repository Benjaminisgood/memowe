import io
import json
from datetime import timedelta
from unittest.mock import patch
from zipfile import ZipFile

from django.test import TestCase

from . import pairroom
from .tests import ApiMixin


class TeaRoomTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.initial = self.snapshot(self.at)
        self.cards = {c["kind"]: c for c in self.initial["pairroom"]["cards"]}

    def card(self, kind, token):
        key = self.cards[kind]["id"]
        return next(c for c in self.snapshot(token)["pairroom"]["cards"] if c["id"] == key)

    def act(self, kind, token, action, expected=200, **fields):
        key = self.cards[kind]["id"]
        return self.api("POST", f"pairroom/{key}/{action}", fields, token, expected)

    def downloaded(self, token, shared=False):
        query = {"scope": "personal"}
        if shared:
            peer = self.bt if token == self.at else self.at
            req = self.api("POST", "export/requests", token=token)["id"]
            self.api("POST", f"export/requests/{req}/approve", token=peer)
            query = {"scope": "shared", "request_id": req}
        response = self.client.get("/api/export", query, headers={"Authorization": f"Bearer {token}"})
        self.assertEqual(response.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(response.streaming_content))) as archive:
            return json.loads(archive.read("memowe.json"))["pairroom"]

    def test_consent_visibility_exports_followup_withdrawal_and_economy(self):
        a, b, kind = self.at, self.bt, "question"
        answer, other, sentence = "我留意到你记住了我的口味", "给我留了靠窗的位置", "下次我们还去那家店"
        self.act(kind, a, "answer", 409, answer=answer)
        self.act(kind, a, "join")
        self.act(kind, a, "answer", answer=answer)
        self.act(kind, a, "answer", answer=answer)
        self.act(kind, a, "answer", 409, answer="不同的提交")
        self.act(kind, a, "reply", 409, text=sentence)
        self.assertEqual(self.card(kind, a)["status"], "waiting")
        self.assertEqual(self.downloaded(a)[0]["mine"]["answer"], answer)
        self.assertNotIn(answer, json.dumps(self.snapshot(b), ensure_ascii=False))
        self.assertEqual(self.downloaded(b), [])
        self.assertEqual(self.downloaded(b, shared=True), [])
        self.act(kind, b, "skip")
        self.assertFalse(self.card(kind, a)["partner_joined"])
        self.act(kind, b, "join")
        self.assertNotIn(answer, json.dumps(self.snapshot(b), ensure_ascii=False))
        self.act(kind, b, "answer", answer=other)
        card = self.card(kind, a)
        self.assertEqual(card["status"], "revealed")
        self.assertEqual({r["answer"] for r in card["answers"]}, {answer, other})
        self.act(kind, a, "reply", text=sentence)
        self.assertEqual(self.card(kind, b)["replies"][0]["text"], sentence)
        self.assertEqual(len(self.downloaded(b, shared=True)[0]["answers"]), 2)
        self.assertNotIn(answer, json.dumps(self.downloaded(b), ensure_ascii=False))
        self.act(kind, a, "skip")
        self.assertEqual(self.card(kind, b)["status"], "waiting")
        self.assertEqual(self.card(kind, b)["replies"], [])
        self.assertNotIn(answer, json.dumps(self.snapshot(b), ensure_ascii=False))
        self.assertNotIn(other, json.dumps(self.snapshot(a), ensure_ascii=False))
        self.assertEqual(self.downloaded(a), [])
        self.assertEqual(self.downloaded(b, shared=True), [])
        self.assertEqual(self.snapshot(a)["wallet"], self.initial["wallet"])
        self.assertEqual(self.snapshot(a)["venues"], self.initial["venues"])

    def test_quiz_and_challenge_require_explicit_inputs(self):
        a, b, quiz, both = self.at, self.bt, "quiz", "challenge"
        x, y, z = self.cards[quiz]["options"]
        self.act(quiz, a, "join")
        self.act(quiz, a, "answer", 400, answer=x)
        self.act(quiz, a, "answer", 400, answer=x, guess="无效")
        self.act(quiz, a, "answer", answer=x, guess=y)
        self.assertEqual(self.card(quiz, b)["answers"], [])
        self.act(quiz, b, "join")
        self.act(quiz, b, "answer", answer=y, guess=z)
        self.assertEqual([(r["answer"], r["guess"]) for r in self.card(quiz, a)["answers"]], [(x, y), (y, z)])
        self.act(both, a, "join")
        self.act(both, a, "answer", 409, answer="一起完成了")
        self.act(both, b, "skip")
        self.act(both, a, "answer", 409, answer="一起完成了")
        self.act(both, b, "join")
        self.act(both, a, "answer", answer="一起完成了")
        self.assertEqual(self.card(both, b)["answers"], [])
        self.act(both, b, "answer", answer="最喜欢刚开始的那一刻")
        self.assertEqual(self.card(both, a)["status"], "revealed")
        self.assertEqual(self.snapshot(a)["wallet"], self.initial["wallet"])

    def test_date_change_history_and_pair_isolation(self):
        a, b = self.at, self.bt
        outsider = self.api("POST", "spaces", {"name": "另一个空间"})["token"]
        self.act("question", a, "join")
        self.act("question", a, "answer", answer="昨天封存的内容")
        version = self.snapshot(b)["version"]
        self.assertEqual(self.api("GET", f"state?since={version}", token=b)["unchanged"], True)
        tomorrow = pairroom.today() + timedelta(days=1)
        with patch.object(pairroom, "today", return_value=tomorrow):
            new = self.api("GET", f"state?since={version}", token=b)
            self.assertEqual(len(new["pairroom"]["cards"]), 4)
            self.assertNotEqual(new["version"], version)
            self.assertEqual(self.card("question", b)["answers"], [])
            self.assertEqual(len(self.snapshot(outsider)["pairroom"]["cards"]), 3)
            self.act("question", outsider, "join", 404)
            self.act("question", b, "join")
            self.act("question", b, "answer", answer="第二天也能自愿完成")
            self.assertEqual(self.card("question", a)["status"], "revealed")
