from uuid import uuid4

from django.test import TestCase

from core.api import Problem
from core.models import Member, Message, Space
from . import wishes


class WishAndListenTests(TestCase):
    def setUp(self):
        self.room = Space.objects.create()
        self.me, self.partner = [Member.objects.create(
            slot=slot, name=name, space=self.room, token_hash=str(uuid4()), recovery_hash=str(uuid4()),
        ) for slot, name in ((1, "小羽"), (2, "南瓜"))]
        self.source = self.say(self.partner, "等天冷了一起吃栗子。")

    def say(self, author, text):
        return Message.objects.create(id=uuid4(), space=author.space, author=author, text=text)

    def test_sources_have_shared_attribution_deduplicate_and_follow_withdrawal(self):
        source = {"source_id": str(self.source.id), "author_id": "forged", "text": "篡改的愿望"}
        jar = wishes.start("wishes", self.me, source)
        self.assertNotIn(self.source.text, str(jar))
        self.assertNotIn(source["text"], str(jar))
        self.assertEqual(jar, wishes.act("wishes", self.partner, jar, "add", source))
        drawn = wishes.act("wishes", self.partner, jar, "draw", {})
        for seat in [self.me, self.partner]:
            visible = wishes.view("wishes", seat, drawn)
            self.assertEqual(visible["drawn_id"], str(self.source.id))
            self.assertEqual(visible["items"], [{
                "source_id": str(self.source.id), "author_id": str(self.partner.id), "author_name": self.partner.name,
                "text": self.source.text, "fulfilled": False,
            }])
        marked = wishes.act("wishes", self.me, drawn, "fulfill", source)
        self.assertTrue(wishes.view("wishes", self.partner, marked)["items"][0]["fulfilled"])
        self.assertEqual(wishes.act("wishes", self.partner, marked, "fulfill", source), marked)
        Message.objects.filter(pk=self.source.pk).update(withdrawn=True)
        for seat in (self.me, self.partner):
            result = wishes.view("wishes", seat, marked)
            self.assertEqual(result["items"], [])
            self.assertIsNone(result["drawn_id"])
        with self.assertRaises(Problem):
            wishes.act("wishes", self.partner, jar, "fulfill", source)

    def test_random_draw_only_uses_visible_unfulfilled_sources(self):
        other = self.say(self.me, "周末想一起坐轮渡")
        jar = wishes.start("wishes", self.me, {"source_id": str(self.source.id)})
        jar = wishes.act("wishes", self.partner, jar, "add", {"source_id": str(other.id)})
        first = wishes.act("wishes", self.me, jar, "draw", {})
        second = wishes.act("wishes", self.partner, first, "draw", {})
        self.assertNotEqual(first["drawn_id"], second["drawn_id"])
        marked = wishes.act("wishes", self.partner, second, "fulfill", {"source_id": second["drawn_id"]})
        self.assertEqual(wishes.act("wishes", self.me, marked, "draw", {})["drawn_id"], first["drawn_id"])
        Message.objects.filter(id=first["drawn_id"]).update(withdrawn=True)
        with self.assertRaises(Problem):
            wishes.act("wishes", self.me, marked, "draw", {})

    def test_textless_unshared_or_invalid_sources_cannot_be_saved(self):
        stranger = Member.objects.create(slot=1, name="其他", space=Space.objects.create(),
                                        token_hash=str(uuid4()), recovery_hash=str(uuid4()))
        for key in [str(self.say(stranger, "另一空间").id), str(self.say(self.me, "").id), "not-a-uuid", None]:
            with self.subTest(key=key), self.assertRaises(Problem):
                wishes.start("wishes", self.me, {"source_id": key})

    def test_listening_card_only_starts_with_explicit_need_and_only_owner_can_close(self):
        with self.assertRaises(Problem):
            wishes.start("listen", self.me, {"source_id": str(self.source.id)})
        state = wishes.start("listen", self.partner, {"need": "company", "acknowledged": True})
        self.assertEqual(state, {"phase": "active", "initiator": 2, "need": "company", "acknowledged": False})
        for seat, action in [(self.partner, "ack"), (self.me, "end")]:
            with self.assertRaises(Problem):
                wishes.act("listen", seat, state, action, {})
        acked = wishes.act("listen", self.me, state, "ack", {})
        self.assertTrue(wishes.view("listen", self.partner, acked)["acknowledged"])
        self.assertEqual(wishes.act("listen", self.me, acked, "ack", {}), acked)
        done = wishes.act("listen", self.partner, acked, "end", {})
        self.assertEqual(done["phase"], "done")
        with self.assertRaises(Problem):
            wishes.act("listen", self.me, done, "ack", {})
