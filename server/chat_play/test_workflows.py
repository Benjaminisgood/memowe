"""Exercise the public plugin API over HTTP with independently authenticated partners."""
from datetime import timedelta
from unittest import SkipTest
from uuid import uuid4

import requests
from django.apps import apps
from django.test import LiveServerTestCase, override_settings
from django.utils import timezone

if not apps.is_installed("chat_play"):
    raise SkipTest("Optional chat-play app is disabled")

from core.models import Message
from .models import PlayRoom


@override_settings(STATIC_URL="/test-static/", MEDIA_URL="/test-media/")
class ChatPlayHTTPTests(LiveServerTestCase):
    def setUp(self):
        super().setUp()
        self.http = requests.Session()
        self.http.trust_env = False
        self.addCleanup(self.http.close)
        a = self.api("POST", "spaces", body={"name": "溪"})
        b = self.api("POST", "join", body={"name": "雨", "invite": a["invite"]})
        self.a, self.b = a["token"], b["token"]
        self.other = self.api("POST", "spaces", body={"name": "其他"})["token"]

    def api(self, method, path, token=None, body=None, expected=200):
        headers = {"Authorization": "Bearer " + token} if token else {}
        response = self.http.request(method, self.live_server_url + "/api/" + path,
                                     headers=headers, json=body, timeout=8)
        self.assertEqual(response.status_code, expected, response.text[:400])
        return response.json()

    def plugin(self, action, token, fields=None, expected=200):
        return self.api("GET" if action == "overview" else "POST", "plugins/chat-play/" + action,
                        token, fields, expected)

    def preference(self, kind, token, enabled=True, recognition=None):
        body = {"kind": kind, "enabled": enabled}
        if recognition is not None:
            body["recognition"] = recognition
        return self.plugin("preference", token, body)

    def enable(self, kind):
        self.preference(kind, self.a)
        return self.preference(kind, self.b)

    def state(self, kind, token):
        return self.plugin("state", token, {"kind": kind})

    def act(self, kind, token, action, revision=None, expected=200, **fields):
        if revision is None:
            revision = self.state(kind, token)["revision"]
        return self.plugin("change", token, {"kind": kind, "action": action, "data": fields, "revision": revision},
                           expected)

    def say(self, token, text):
        key = str(uuid4())
        self.api("POST", "messages", token, {"id": key, "text": text})
        return key

    def snapshots(self):
        return [self.api("GET", "state", token) for token in (self.a, self.b)]

    def test_two_members_play_all_six_without_writing_to_normal_chat(self):
        original = self.say(self.a, "我小时候最怕打雷")
        wish = self.say(self.b, "下次一起去看海")
        code_msg = self.say(self.b, "月球下班了")
        before = self.snapshots()
        self.assertFalse(PlayRoom.objects.exists())
        catalog = self.plugin("overview", self.a)["plugins"]
        self.assertEqual(set(catalog), {"dinner", "wishes", "listen", "code", "draw", "guess"})
        for kind in catalog:
            self.assertFalse(catalog[kind]["enabled"])
            self.assertEqual(self.state(kind, self.a)["state"], {})
            self.preference(kind, self.b, False)
            self.act(kind, self.a, "start", expected=403)
        self.assertFalse(PlayRoom.objects.exists())
        for kind in catalog:
            self.preference(kind, self.a)
            self.act(kind, self.a, "start", expected=403)
            self.preference(kind, self.b)

        phase = self.act("dinner", self.a, "start")
        self.act("dinner", self.a, "pick", options=["砂锅粥", "面条"])
        self.assertFalse(self.state("dinner", self.b)["state"].get("my_options"))
        self.act("dinner", self.b, "pick", revision=phase["revision"], options=["砂锅粥", "饭团"], expected=409)
        self.act("dinner", self.b, "pick", options=["砂锅粥", "饭团"])
        self.act("dinner", self.a, "veto", option="面条")
        dinner = self.act("dinner", self.b, "veto", option="饭团")
        self.assertEqual(dinner["state"]["winner"], "砂锅粥")
        self.assertEqual(self.state("dinner", self.a)["state"]["winner"], "砂锅粥")

        self.act("wishes", self.b, "start", source_id=wish)
        drawn = self.act("wishes", self.a, "draw")
        self.assertEqual(drawn["state"]["drawn_id"], wish)
        self.assertEqual(drawn["state"]["items"][0]["text"], "下次一起去看海")
        self.act("wishes", self.b, "fulfill", source_id=wish)
        self.assertTrue(self.state("wishes", self.a)["state"]["items"][0]["fulfilled"])

        self.act("listen", self.a, "start", need="company")
        self.act("listen", self.a, "ack", expected=403)
        self.act("listen", self.b, "ack")
        self.assertTrue(self.plugin("overview", self.a)["plugins"]["listen"]["acknowledged"])
        self.act("listen", self.b, "end", expected=403)
        self.assertEqual(self.act("listen", self.a, "end")["state"]["phase"], "done")

        self.act("guess", self.b, "start", source_id=original, prefix="我小时候最怕")
        prompt = self.state("guess", self.a)["state"]
        self.assertEqual(prompt["prefix"], "我小时候最怕")
        self.assertNotIn("original", prompt)
        self.assertNotIn("source_id", prompt)
        self.act("guess", self.b, "guess", answer="虫子", expected=403)
        self.assertEqual(self.act("guess", self.a, "guess", answer="虫子")["state"]["original"], "我小时候最怕打雷")

        self.act("draw", self.b, "start")
        first = self.act("draw", self.b, "stroke", color="sun", points=[[50, 500]])
        self.assertEqual(first["state"]["turn_slot"], 1)
        self.act("draw", self.b, "stroke", color="sun", points=[[50, 600]], expected=409)
        self.act("draw", self.a, "stroke", color="blue", points=[[10, 11], [50, 66]])
        self.act("draw", self.b, "finish")
        self.assertEqual([s["slot"] for s in self.state("draw", self.a)["state"]["strokes"]], [2, 1])

        self.act("code", self.a, "start")
        rule = self.act("code", self.a, "add", phrase="月球下班了", sticker_id="night")["state"]["rules"][0]
        self.assertEqual(self.plugin("overview", self.b)["codes"], [{"id": rule["id"], "phrase": "月球下班了"}])
        self.act("code", self.a, "tap", id=rule["id"], source_id=code_msg)
        self.assertEqual(self.state("code", self.b)["state"]["event"]["reacted_by"], [1])
        self.assertEqual(self.plugin("overview", self.other)["codes"], [])
        self.assertEqual(before, self.snapshots())

    def test_recognition_requires_both_authorizations_and_a_live_recent_message(self):
        def matches(token, ids):
            return self.plugin("recognize", token, {"ids": ids})["matches"]
        old = self.say(self.a, "晚饭吃什么")
        self.preference("dinner", self.a, recognition=True)
        self.preference("dinner", self.b, recognition=False)
        self.assertEqual(matches(self.b, [self.say(self.a, "今晚吃什么")]), [])
        self.preference("dinner", self.b, recognition=True)
        current = self.say(self.b, "晚饭吃什么")
        self.assertEqual(matches(self.a, [old, current]), [{"id": current, "kind": "dinner", "intent":"open"}])
        foreign = self.say(self.other, "晚饭吃什么")
        expired = self.say(self.a, "晚饭吃什么")
        Message.objects.filter(id=expired).update(created_at=timezone.now()-timedelta(hours=1))
        self.assertEqual(matches(self.a, [foreign, expired]), [])
        self.api("DELETE", "messages/" + current, self.b)
        self.assertEqual(matches(self.b, [current]), [])
        self.preference("dinner", self.b, enabled=False)
        off = self.say(self.a, "晚饭吃什么")
        self.assertEqual(matches(self.a, [off]), [])
        self.preference("dinner", self.b, recognition=True)
        self.assertEqual(matches(self.a, [off]), [])
        for token in [self.a, self.b]:
            self.preference("listen", token, recognition=True)
            self.preference("wishes", token, recognition=True)
        listening = self.say(self.a, "可以听我说会儿吗")
        wish = self.say(self.a, "等天冷了想去看海")
        outing = self.say(self.b, "周末干嘛")
        self.assertEqual(matches(self.b, [listening]), [])
        self.assertEqual(matches(self.a, [listening]), [{"id":listening, "kind":"listen", "intent":"open"}])
        self.assertEqual(matches(self.b, [wish, outing]), [{"id":wish,"kind":"wishes","intent":"save"},
                                                          {"id":outing,"kind":"wishes","intent":"draw"}])

    def test_withdrawal_disable_and_scoping_apply_to_every_existing_room(self):
        mine, foreign = self.say(self.a, "我们下次去坐缆车"), self.say(self.other, "我们下次去坐缆车")
        for kind in ("wishes","guess","code"):
            self.enable(kind)
        self.act("wishes", self.b, "start", source_id=mine)
        self.act("wishes", self.a, "add", source_id=foreign, expected=404)
        self.act("guess", self.a, "start", prefix="我们", source_id=foreign, expected=404)
        self.act("guess", self.b, "start", prefix="我们", source_id=mine)
        self.act("code", self.b, "start")
        rule_id = self.act("code", self.a, "add", phrase="我们下次去坐缆车", sticker_id="cheer")["state"]["rules"][0]["id"]
        self.act("code", self.b, "tap", id=rule_id, source_id=foreign, expected=404)
        self.act("code", self.b, "tap", id=rule_id, source_id=mine)
        self.api("DELETE", "messages/" + mine, self.a)
        self.assertIsNone(self.state("code", self.b)["state"]["event"])
        self.assertEqual(self.state("wishes", self.b)["state"]["items"], [])
        self.assertTrue(self.state("guess", self.b)["state"]["withdrawn"])
        self.act("guess", self.a, "guess", answer="甜品店", expected=409)
        for kind in ("wishes", "guess", "code"):
            self.preference(kind, self.a, enabled=False)
            self.assertEqual(self.state(kind, self.b)["state"], {})
            self.assertEqual(self.state(kind, self.other)["state"], {})
            self.act(kind, self.b, "start", expected=403)
        self.assertEqual(self.plugin("overview", self.b)["codes"], [])
