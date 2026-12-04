import base64
import json
from pathlib import Path
from types import SimpleNamespace
from uuid import uuid4

from django.test import SimpleTestCase, TestCase

from core.api import Problem
from core.models import ChatSticker, Member, Message, Space
from . import art


class DrawingTests(SimpleTestCase):
    def test_turns_undo_bounds_and_finish(self):
        me, peer = SimpleNamespace(slot=1), SimpleNamespace(slot=2)
        board = art.start("draw", peer, {})
        stroke = {"color": "berry", "points": [[123, 765], [1000, 0]]}
        with self.assertRaises(Problem):
            art.act("draw", me, board, "stroke", stroke)
        for bad in ([[True, 2]], [[-1, 20]], [[0, 10]] * 97, []):
            with self.subTest(bad=bad[:1]), self.assertRaises(Problem):
                art.act("draw", peer, board, "stroke", {**stroke, "points": bad})
        one = art.act("draw", peer, board, "stroke", stroke)
        self.assertEqual(one["turn_slot"], 1)
        self.assertEqual(board["strokes"], [])
        with self.assertRaises(Problem):
            art.act("draw", peer, one, "finish", {})
        with self.assertRaises(Problem):
            art.act("draw", me, one, "undo", {})
        undone = art.act("draw", peer, one, "undo", {})
        self.assertEqual(undone, board)
        two = art.act("draw", me, one, "stroke", {"color":"leaf","points":[[100, 120]]})
        result = art.act("draw", me, two, "finish", {})
        self.assertEqual([line["slot"] for line in result["strokes"]], [2, 1])
        self.assertEqual(result["phase"], "done")
        with self.assertRaises(Problem):
            art.act("draw", peer, result, "stroke", stroke)


class CodeTests(TestCase):
    def setUp(self):
        def member(space, slot):
            return Member.objects.create(space=space, slot=slot, name=str(slot), token_hash=str(uuid4()),
                                         recovery_hash=str(uuid4()))
        space = Space.objects.create()
        self.me = member(space, 1)
        self.partner = member(space, 2)
        self.stranger = member(Space.objects.create(), 1)
        self.phrase = '月球下班了'
        self.sticker = ChatSticker.objects.create(id=uuid4(), author=self.partner, space=space,
                                                 caption='下班小猫', style='hug')
        self.recording = base64.b64encode(
            (Path(__file__).parents[1] / "core" / "testdata" / "short-aac.m4a").read_bytes()
        ).decode()
        self.draft = {"phrase": self.phrase, "sticker_id": str(self.sticker.pk), "audio": self.recording}
        self.state = art.act("code", self.me, art.start("code", self.me, {}), "add", self.draft)
        self.rule = self.state["rules"][0]

    def source(self, who, text):
        return str(Message.objects.create(author=who, space=who.space, id=uuid4(), text=text).id)

    def change(self, action, fields, who=None):
        return art.act("code", who or self.me, self.state, action, {"id": self.rule["id"], **fields})

    def test_permission_validation_and_private_audio(self):
        self.assertEqual(art.sound(self.partner, self.state, self.rule["id"]), self.recording)
        self.assertNotIn(self.recording, json.dumps(art.view("code", self.partner, self.state)))
        self.assertTrue(art.view("code", self.partner, self.state)["rules"][0]["has_sound"])
        for fields in [
            {**self.draft, "audio": "not/base#64"}, {**self.draft, "audio": "QUJD"}, {**self.draft, "phrase": "  "},
            {**self.draft, "sticker_id": str(uuid4())}, {**self.draft, "audio": "A"*400000},
        ]:
            with self.subTest(fields=str(fields)[:45]), self.assertRaises(Problem):
                self.change("edit", fields)
        with self.assertRaises(Problem):
            self.change("edit", self.draft, who=self.partner)
        with self.assertRaises(Problem):
            self.change("remove", {}, who=self.partner)
        with self.assertRaises(Problem):
            art.act("code", self.stranger, {}, "add", self.draft)
        with self.assertRaises(Problem):
            self.change("add", self.draft)
        self.state = self.change("edit", {**self.draft, "audio":None, "phrase":"小猫到家"})
        with self.assertRaises(Problem):
            art.sound(self.me, self.state, self.rule["id"])
        self.assertEqual(self.change("remove", {})["rules"], [])

    def test_trigger_source_must_be_exact_shared_and_visible_after_tap(self):
        for source in [self.source(self.stranger, self.phrase), self.source(self.me, self.phrase+"了吗"), str(uuid4())]:
            with self.assertRaises(Problem):
                self.change("tap", {"source_id":source}, self.partner)
        real = self.source(self.me, self.phrase)
        self.state = self.change("tap", {"source_id":real}, self.partner)
        self.assertEqual(self.state["event"]["reacted_by"], [2])
        self.assertEqual(self.change("tap", {"source_id":real}, self.partner), self.state)
        self.assertEqual(art.view("code", self.me, self.state)["event"]["source_slot"], 1)
        Message.objects.filter(id=real).update(text="", withdrawn=True)
        self.assertIsNone(art.view("code", self.partner, self.state)["event"])
        with self.assertRaises(Problem):
            self.change("tap", {"source_id":real}, self.me)
