import json
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
from threading import Event
from unittest import SkipTest
from unittest.mock import patch

from django.apps import apps
from django.db import connection, connections
from django.test import Client, TestCase, TransactionTestCase
from django.test.utils import CaptureQueriesContext
from django.utils import timezone

if not apps.is_installed("child_visit"):
    raise SkipTest("Child visitor plugin is not installed")

from core.api import Problem
from core.tests import ApiMixin
from .models import VisitLine, VisitRoom


class Visits(ApiMixin):
    def setUp(self):
        self.pair()

    def post(self, action, token, expected=200, **fields):
        return self.api("POST", "plugins/child-visit/" + action, fields, token, expected)

    def state(self, token):
        return self.api("GET", "plugins/child-visit/state", token=token)

    def enable(self):
        self.post("preferences", self.at, enabled=True)
        self.post("preferences", self.bt, enabled=True)

    def invite(self):
        self.enable()
        return self.post("invite", self.at)["visit"]["id"]

    def enter(self):
        key = self.invite()
        self.post("decision", self.at, visit_id=key, accept=True)
        return self.post("decision", self.bt, visit_id=key, accept=True)["visit"]

    def turn(self, token, visit_id, text, key=None, expected=200):
        return self.post("message", token, expected, visit_id=visit_id, id=key or str(uuid.uuid4()), text=text)


class VisitWorkflowTests(Visits, TestCase):
    def test_presence_poll_never_reads_the_transcript_even_when_both_are_chatting(self):
        route = "plugins/child-visit/presence"
        self.api("GET", route, expected=401)
        self.enable()
        deadline = VisitRoom.objects.get().next_invite_at
        with patch("child_visit.views.timezone.now", return_value=deadline):
            pending = self.api("GET", route, token=self.at)["visit"]
            self.assertEqual((pending["status"], pending["messages"]), ("invited", []))
            key = pending["id"]
            self.post("decision", self.at, visit_id=key, accept=True)
            self.post("decision", self.bt, visit_id=key, accept=True)
            with patch("child_visit.persona.reply", return_value="屋里的悄悄话"):
                self.turn(self.at, key, "让我们偷偷数到三")
            full = self.state(self.bt)
            self.assertEqual(len(full["visit"]["messages"]), 3)
            with CaptureQueriesContext(connection) as queries:
                presence = self.api("GET", route + "?include_messages=true", token=self.bt)
            self.assertFalse(any("child_visit_visitline" in q["sql"].lower() for q in queries))
            full["visit"]["messages"] = []
            self.assertEqual(presence, full)

    @patch("child_visit.persona.reply")
    @patch("child_visit.persona.opening", return_value="今天的船是什么颜色呀？")
    @patch("core.api.notify")
    def test_only_distinct_members_can_open_each_invitation_and_host_never_changes(self, notify, opening, reply):
        self.api("POST", "messages", {"id": str(uuid.uuid4()), "text": "双人私聊不交给模型"}, self.at)
        notify.reset_mock()
        original = self.snapshot(self.at)
        self.api("GET", "plugins/child-visit/state", expected=401)
        self.assertEqual(self.state(self.at), {"enabled": False, "partner_enabled": False, "can_invite": False, "visit": None})
        self.post("preferences", self.at, enabled=False)
        self.assertFalse(VisitRoom.objects.exists())
        self.post("preferences", self.at, enabled=True)
        self.post("invite", self.at, 409)
        self.assertEqual(self.state(self.bt)["enabled"], False)
        self.assertTrue(self.state(self.bt)["partner_enabled"])
        self.post("preferences", self.bt, 400, enabled="true")
        key = self.invite()
        mine = self.post("decision", self.at, visit_id=key, accept=True)["visit"]
        self.assertEqual(mine["messages"], [])
        self.assertEqual(mine, self.post("decision", self.at, visit_id=key, accept=True)["visit"])
        self.turn(self.at, key, "让它来吧", expected=409)
        self.assertEqual(self.state(self.bt)["visit"]["my_accepted"], False)
        opening.assert_not_called()
        reply.assert_not_called()

        now_active = self.post("decision", self.bt, visit_id=key, accept=True)
        self.assertEqual(now_active, self.post("decision", self.bt, visit_id=key, accept=True))
        self.assertEqual(now_active["visit"]["messages"][0]["text"], "今天的船是什么颜色呀？")
        opening.assert_called_once_with()
        self.assertEqual(self.post("invite", self.bt), now_active)
        reply.return_value = "那我给红船画一扇小窗。"
        message_id = str(uuid.uuid4())
        result = self.turn(self.at, key, "小船是红色的", message_id)
        self.assertEqual(result, self.turn(self.at, key, "小船是红色的", message_id))
        reply.assert_called_once_with([
            {"speaker": "child", "text": "今天的船是什么颜色呀？"}, {"speaker": "first", "text": "小船是红色的"},
        ])
        self.assertEqual([line["speaker"] for line in self.state(self.bt)["visit"]["messages"]], ["child", "partner", "child"])
        self.turn(self.bt, key, "偷用编号", message_id, 409)
        self.turn(self.at, key, "偷偷改写", message_id, 409)
        self.turn(self.bt, key, "窗户是方的")
        self.assertEqual(reply.call_args.args[0][-1]["speaker"], "second")
        self.assertEqual(self.snapshot(self.at), original)
        notify.assert_not_called()
        self.assertIsNone(self.post("end", self.bt, visit_id=key)["visit"])
        self.assertIsNone(self.post("end", self.bt, visit_id=key)["visit"])
        self.assertFalse(VisitLine.objects.exists())
        self.post("invite", self.at, 409)
        self.turn(self.at, key, "已经结束", expected=404)

    @patch("child_visit.persona.reply")
    def test_timer_uses_one_persisted_invitation_and_never_survives_a_no(self, reply):
        moment = timezone.now()
        with patch("child_visit.views.timezone.now", return_value=moment):
            self.enable()
            deadline = VisitRoom.objects.get().next_invite_at
            self.assertGreaterEqual(deadline, moment + timedelta(hours=6))
            self.assertLessEqual(deadline, moment + timedelta(hours=24))
            self.assertIsNone(self.state(self.bt)["visit"])
            self.post("preferences", self.bt, enabled=True)
            self.assertEqual(VisitRoom.objects.get().next_invite_at, deadline)
        with patch("child_visit.views.timezone.now", return_value=deadline):
            first = self.state(self.at)["visit"]
            self.assertEqual(first["id"], self.state(self.bt)["visit"]["id"])
            self.post("decision", self.at, visit_id=first["id"], accept=True)
            self.post("decision", self.bt, visit_id=first["id"], accept=False)
            again = self.post("decision", self.bt, visit_id=first["id"], accept=False)
            self.assertIsNone(again["visit"])
            self.assertFalse(again["can_invite"])
            self.post("decision", self.at, 404, visit_id=first["id"], accept=True)
            self.post("preferences", self.at, enabled=False)
            self.post("preferences", self.at, enabled=True)
            self.post("invite", self.at, 409)
        with patch("child_visit.views.timezone.now", return_value=deadline + timedelta(hours=1)):
            second = self.post("invite", self.bt)["visit"]
            self.assertNotEqual(second["id"], first["id"])
            self.assertEqual((second["my_accepted"], second["partner_accepted"]), (False, False))
        with patch("child_visit.views.timezone.now", return_value=deadline + timedelta(hours=3)):
            self.assertIsNone(self.state(self.at)["visit"])
            self.post("decision", self.at, 404, visit_id=second["id"], accept=True)
        reply.assert_not_called()

    def test_unrelated_space_and_old_visit_cannot_read_or_mutate_another_visit(self):
        active = self.enter()
        key = active["id"]
        outside = self.api("POST", "spaces", {"name": "其他空间"})["token"]
        self.assertIsNone(self.state(outside)["visit"])
        self.turn(outside, key, "路过", expected=404)
        self.post("end", outside, 404, visit_id=key)
        self.post("decision", outside, 404, visit_id=key, accept=False)
        self.assertEqual(self.state(self.at)["visit"], active)
        self.post("preferences", self.at, enabled=False)
        self.turn(self.at, key, "已关闭", expected=404)
        self.assertIsNone(self.state(self.bt)["visit"])
        self.assertFalse(VisitLine.objects.exists())

    def test_failed_response_can_retry_same_id_and_old_reply_cannot_resurrect_visit(self):
        key = self.enter()["id"]
        turn_id = str(uuid.uuid4())
        with patch("child_visit.persona.reply", side_effect=Problem("离线了", 503)):
            self.turn(self.bt, key, "你好呀", turn_id, 503)
        self.assertFalse(self.state(self.at)["visit"]["replying"])
        self.assertEqual(VisitLine.objects.count(), 1)
        with patch("child_visit.persona.reply", return_value="嘿嘿"):
            self.turn(self.bt, key, "你好呀", turn_id)
        def disable(_history):
            self.post("preferences", self.at, enabled=False)
            return "过期的话"
        with patch("child_visit.persona.reply", side_effect=disable):
            self.turn(self.bt, key, "再见啦", expected=404)
        self.assertFalse(VisitLine.objects.exists())
        self.assertIsNone(self.state(self.bt)["visit"])

    def test_token_rotation_rejects_old_model_completion_and_releases_reservation(self):
        key = self.enter()["id"]
        def rotate(_):
            self.api("POST", "recover", {"recovery": self.b["recovery"]})
            return "过期设备的话"
        with patch("child_visit.persona.reply", side_effect=rotate):
            self.turn(self.bt, key, "该换设备了", expected=401)
        self.assertEqual(VisitLine.objects.count(), 1)
        self.assertFalse(self.state(self.at)["visit"]["replying"])

    def test_idle_expiry_erases_transcript_and_next_visit_has_no_previous_history(self):
        now = timezone.now()
        with patch("child_visit.views.timezone.now", return_value=now):
            key = self.enter()["id"]
            with patch("child_visit.persona.reply", return_value="星星船"):
                self.turn(self.at, key, "我们上次的船")
        with patch("child_visit.views.timezone.now", return_value=now + timedelta(hours=1)):
            self.assertIsNone(self.state(self.bt)["visit"])
            self.assertEqual(VisitLine.objects.count(), 0)
        with patch("child_visit.views.timezone.now", return_value=now + timedelta(hours=2)):
            new_key = self.enter()["id"]
            self.assertNotEqual(new_key, key)
            self.turn(self.at, key, "晚到", expected=404)
            with patch("child_visit.persona.reply", return_value="来啦") as reply:
                self.turn(self.bt, new_key, "来玩新游戏")
            self.assertEqual(len(reply.call_args.args[0]), 2)
            self.assertNotIn("星星船", str(reply.call_args.args))

    def test_model_reads_bounded_visit_history_and_validates_message_length(self):
        key = self.enter()["id"]
        self.turn(self.at, key, " ", expected=400)
        self.turn(self.at, key, "字" * 601, expected=400)
        room = VisitRoom.objects.get()
        VisitLine.objects.bulk_create([VisitLine(room=room, speaker="first", text=str(i)) for i in range(20)])
        with patch("child_visit.persona.reply", return_value="最后一颗啦") as reply:
            self.turn(self.bt, key, "数到哪了")
        history, = reply.call_args.args
        self.assertEqual(len(history), 16)
        self.assertEqual(history[0]["text"], "5")
        self.assertEqual(history[-1], {"speaker": "second", "text": "数到哪了"})


class VisitConcurrencyTests(Visits, TransactionTestCase):
    def test_slow_model_does_not_lock_out_partner_or_publish_after_rejection(self):
        if connection.vendor == "sqlite" and "memory" in str(connection.settings_dict["NAME"]):
            self.skipTest("File SQLite or PostgreSQL is needed for independent concurrent connections")
        key = self.enter()["id"]
        started, finish = Event(), Event()
        turn_id = str(uuid.uuid4())
        def slow(_):
            self.assertFalse(connection.in_atomic_block)
            started.set()
            self.assertTrue(finish.wait(8))
            return "已经过期的回应"
        def send():
            try:
                body = json.dumps({"visit_id": key, "id": turn_id, "text": "一块搭桥"})
                return Client().post("/api/plugins/child-visit/message", data=body, content_type="application/json",
                                     headers={"Authorization": "Bearer " + self.at}).status_code
            finally:
                connections.close_all()
        with patch("child_visit.persona.reply", side_effect=slow) as reply, ThreadPoolExecutor(max_workers=1) as pool:
            result = pool.submit(send)
            try:
                self.assertTrue(started.wait(6))
                self.assertTrue(self.state(self.bt)["visit"]["replying"])
                self.turn(self.bt, key, "加个墩子", expected=409)
                self.turn(self.at, key, "一块搭桥", turn_id, 409)
                self.post("end", self.bt, visit_id=key)
            finally:
                finish.set()
            self.assertEqual(result.result(timeout=8), 404)
        reply.assert_called_once()
        self.assertIsNone(self.state(self.bt)["visit"])
        self.assertFalse(VisitLine.objects.exists())
