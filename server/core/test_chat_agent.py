import json
from datetime import timedelta
from unittest.mock import MagicMock, patch

from django.test import Client, TestCase, TransactionTestCase, override_settings
from django.db import connection, connections
from django.utils import timezone

from . import agent_turns, glb
from .api import Problem
from .models import Activity, AgentTurn, Contribution, Message, MuseumExhibit, PushJob
from .tests import ApiMixin, uid


class ChatAgentTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.outside = self.api("POST", "spaces", {"name": "另一空间"})["token"]

    def say(self, text, token=None, **extra):
        key = uid()
        self.api("POST", "messages", {"id": key, "text": text, **extra}, token or self.at)
        return key

    def mention(self, text="@AI 帮我记下今天", **extra):
        prompt = self.say(text, **extra)
        return AgentTurn.objects.get(prompt_id=prompt)

    def plan(self, tool, result):
        def respond(schema, data, instruction):
            if schema["function"]["name"] == "plan_chat_response":
                return {"tool": tool, "text": result.get("text", ""), "citations": [], "target_id": ""}
            return result
        with patch("core.chat_agent.call_function", side_effect=respond) as calls:
            self.assertTrue(agent_turns.process_one())
        return calls

    def read(self, turn, token=None):
        return next(m for m in self.snapshot(token or self.at)["messages"] if m["id"] == str(turn.pk))

    def vote(self, turn, token, decision="approve", status=200):
        return self.api("POST", f"chat/agent/cards/{turn.pk}/review", {"decision": decision}, token, status)

    def test_model_routes_by_mention_and_server_authenticates_the_actual_speaker(self):
        self.say("写信给 test@ai.com，或 @aiko")
        self.say("海边的公园", self.bt)
        self.assertFalse(AgentTurn.objects.exists())
        t = self.mention("＠AI 谁说了公园？", author_id=self.b.get("id"), utc_offset_minutes=480)
        self.api("POST", "messages", {"id": str(t.prompt_id), "text": "＠AI 谁说了公园？"}, self.at)
        self.assertEqual(AgentTurn.objects.count(), 1)
        calls = self.plan("answer", {"text": "是阿橙说的。"})
        context = calls.call_args.args[1]
        self.assertEqual(context["request"]["speaker"]["id"], str(t.prompt.author_id))
        self.assertEqual([h["speaker"]["name"] for h in context["history"]], ["阿蓝", "阿橙"])
        reply = self.read(t, self.bt)
        self.assertEqual((reply["role"], reply["author_id"], reply["text"]), ("assistant", None, "是阿橙说的。"))
        self.assertEqual(reply["agent_card"]["status"], "answered")
        self.assertFalse(Activity.objects.exists())
        self.vote(t, self.bt, status=409)
        self.api("DELETE", f"messages/{t.pk}", token=self.at, expected=403)
        self.api("DELETE", f"messages/{t.prompt_id}", token=self.at)
        self.assertNotIn("是阿橙", self.read(t)["text"])

    def test_edit_into_a_mention_replans_once_and_stale_votes_never_apply(self):
        self.api("POST", "devices", {"platform": "ios", "provider": "apns", "token": "48" * 32}, self.bt)
        prompt = self.say("周末一起吃面")
        old = Message.objects.get(id=prompt)
        path = "messages/" + prompt
        edit = {"text": "周末一起吃面，@AI 帮忙约好", "expected_edit_version": 0}
        self.api("PATCH", path, edit, self.bt, 403)
        self.api("PATCH", path, edit, self.at)
        self.api("PATCH", path, edit, self.at)
        self.api("PATCH", path, {**edit, "text": "过期的改动"}, self.at, 409)
        first = AgentTurn.objects.get(prompt_id=prompt)
        self.assertEqual(old.created_at, first.prompt.created_at)
        self.assertIsNotNone(first.prompt.edited_at)
        self.assertTrue(next(m for m in self.snapshot(self.at)["messages"] if m["id"] == prompt)["can_edit_text"])
        self.assertFalse(next(m for m in self.snapshot(self.bt)["messages"] if m["id"] == prompt)["can_edit_text"])
        self.plan("new_plan", {"title": "吃面", "date": None, "time_note": ""})
        review = f"chat/agent/cards/{first.pk}/review"
        self.api("POST", review, {"decision": "approve", "revision": 1}, self.bt)
        self.api("PATCH", path, {"text": "@AI 改成明天逛公园", "expected_edit_version": 1}, self.at)
        self.assertEqual(AgentTurn.objects.count(), 1)
        self.assertEqual(self.read(first)["agent_card"]["approved_by"], [])
        self.plan("new_plan", {"title": "逛公园", "date": None, "time_note": ""})
        self.assertEqual(PushJob.objects.filter(message=first.reply).count(), 1)
        for who in (self.at, self.bt):
            self.api("POST", review, {"decision": "approve", "revision": 1}, who, 409)
        for who in (self.at, self.bt):
            self.api("POST", review, {"decision": "approve", "revision": 2}, who)
        self.assertEqual(Activity.objects.get().title, "逛公园")
        self.api("PATCH", path, {"text": "@AI 又修改了原话", "expected_edit_version": 2}, self.at)
        self.assertFalse(agent_turns.process_one())
        self.assertEqual(self.read(first)["agent_card"]["status"], "applied")
        self.api("DELETE", path, token=self.at)
        self.api("PATCH", path, {"text": "@AI 不能复活", "expected_edit_version": 3}, self.at, 409)

    def test_edit_removing_mention_cancels_worker_and_original_text_disappears(self):
        turn = self.mention("@AI 解释旧句")
        def edit_during_planning(*args):
            self.api("PATCH", f"messages/{turn.prompt_id}", {"text": "现在是普通聊天", "expected_edit_version": 0}, self.at)
            return {"tool": "answer", "text": "不应出现的旧答复", "target_id": "", "citations": []}
        with patch("core.chat_agent.call_function", side_effect=edit_during_planning):
            self.assertTrue(agent_turns.process_one())
        self.assertEqual(self.read(turn)["agent_card"]["status"], "stale")
        self.assertNotIn("旧答复", self.read(turn)["text"])
        self.assertFalse(agent_turns.process_one())

    def test_distinct_approvals_and_retries_create_exactly_one_journal(self):
        t = self.mention()
        self.plan("journal", {"title": "草莓蛋糕", "description": "顶上有两颗草莓。"})
        self.assertFalse(Activity.objects.exists())
        self.vote(t, self.outside, status=404)
        self.vote(t, self.bt)
        self.vote(t, self.bt)
        self.assertFalse(Activity.objects.exists())
        first = self.read(t)["agent_card"]
        self.assertEqual(len(first["approved_by"]), 1)
        self.assertEqual(first["proposed"]["description"], "顶上有两颗草莓。")
        self.vote(t, self.at)
        self.vote(t, self.at)
        self.vote(t, self.bt)
        self.assertEqual(Activity.objects.count(), 1)
        entry = Activity.objects.get()
        self.assertEqual((entry.status, entry.author_id, entry.source_id), ("journal", t.prompt.author_id, t.prompt_id))
        self.assertEqual(entry.body, "顶上有两颗草莓。")
        self.assertFalse(Contribution.objects.filter(activity=entry).exists())
        self.assertEqual(self.read(t)["agent_card"]["result_id"], str(entry.pk))
        self.assertEqual(self.read(t)["activity_id"], str(entry.pk))
        self.assertEqual(self.read(t)["agent_card"]["status"], "applied")

    def test_decline_without_mutation_and_no_legacy_single_person_bypass(self):
        t = self.mention()
        self.plan("new_plan", {"title": "看电影", "date": "2026-12-06", "time_note": "下午"})
        self.vote(t, self.at)
        self.vote(t, self.bt, "decline")
        self.vote(t, self.bt)
        self.assertFalse(Activity.objects.exists())
        self.assertEqual(self.read(t)["agent_card"]["status"], "declined")
        for old in ["apply", "preview"]:
            self.api("POST", "chat/agent/" + old, {"draft": "old"}, self.at, 410)
        other = self.mention("@ 帮我们约时间")
        self.plan("new_plan", {"title": "看电影", "date": "2026-12-06", "time_note": "下午"})
        self.vote(other, self.at)
        self.vote(other, self.bt)
        self.assertEqual(str(Activity.objects.get().planned_date), "2026-12-06")

    def test_exhibit_model_is_created_only_after_review(self):
        part = {"shape": "sphere", "position": [0, 0, 0], "size": [1, 2, 1], "color": "#ABCD23"}
        t = self.mention()
        self.plan("exhibit", {"title": "草莓", "description": "蛋糕上的草莓", "parts": [part]})
        self.vote(t, self.bt)
        self.assertFalse(MuseumExhibit.objects.exists())
        self.vote(t, self.at)
        exhibit = MuseumExhibit.objects.get()
        glb.validate_glb(bytes(exhibit.content))
        self.assertEqual(self.read(t)["agent_card"]["result_id"], str(exhibit.pk))

    def test_withdrawal_of_recent_chat_invalidates_pending_and_prevents_votes(self):
        source = self.say("我的原话", self.bt)
        t = self.mention()
        self.plan("journal", {"title": "原话", "description": "我的原话"})
        self.vote(t, self.at)
        self.api("DELETE", f"messages/{source}", token=self.bt)
        self.vote(t, self.bt)
        row = self.read(t)
        self.assertEqual(row["agent_card"]["status"], "stale")
        self.assertNotIn("我的原话", json.dumps(row, ensure_ascii=False))
        self.assertFalse(Activity.objects.exists())

    def test_answer_from_shared_line_is_scrubbed_after_withdrawal(self):
        activity = self.create_activity(title="小熊面馆")
        cid = uid()
        self.api("POST", f"activities/{activity}/contributions", {"id": cid, "text": "小熊面馆的私房味道"}, self.bt)
        t = self.mention("@AI 小熊面馆是什么味道")
        self.plan("answer", {"text": "是小熊面馆的私房味道。"})
        self.api("DELETE", f"activities/{activity}/contributions/{cid}", token=self.bt)
        row = self.read(t)
        self.assertNotIn("私房味道", row["text"])
        self.assertEqual(row["agent_card"]["status"], "stale")

    def test_withdrawing_a_revealed_card_line_scrubs_answer_and_followup(self):
        card = uid()
        self.api("POST", "chat/memory-cards", {"id": card, "prompt": "为什么开心？", "date": "2026-12-01"}, self.at)
        self.api("POST", f"chat/memory-cards/{card}/answer", {"text": "只有我知道的原话"}, self.at)
        self.api("POST", f"chat/memory-cards/{card}/answer", {"text": "一起吃饭"}, self.bt)
        first = self.mention("@AI 这张卡写了什么", reply_id=card)
        self.plan("answer", {"text": "只有我知道的原话"})
        second = self.mention("@AI 重述它", reply_id=str(first.pk))
        self.plan("answer", {"text": "只有我知道的原话"})
        self.api("DELETE", f"chat/memory-cards/{card}/answer", token=self.at)
        for t in (first, second):
            row = self.read(t)
            self.assertEqual(row["agent_card"]["status"], "stale")
            self.assertNotIn("只有我知道", json.dumps(row, ensure_ascii=False))

    def test_reclaim_crashed_worker_and_owner_only_retry_or_disconnect(self):
        t = self.mention()
        key, _, lease = agent_turns.claim()
        self.assertEqual(key, t.pk)
        self.assertIsNone(agent_turns.claim())
        AgentTurn.objects.filter(pk=key).update(lease_until=timezone.now() - timedelta(seconds=2))
        with patch("core.mention_planner.plan_turn", side_effect=Problem("模型未连接", 503)):
            self.assertTrue(agent_turns.process_one())
        self.assertEqual(self.read(t)["agent_card"]["status"], "failed")
        path = f"chat/agent/cards/{t.pk}/retry"
        self.api("POST", path, {}, self.bt, 403)
        self.api("POST", path, {}, self.at)
        self.api("POST", path, {}, self.at)
        self.plan("clarify", {"text": "是指哪一个地点？"})
        self.assertEqual(self.read(t)["agent_card"]["tool"], "clarify")
        left = self.mention("@AI 再来一次")
        self.api("POST", "disconnect", token=self.bt)
        self.vote(left, self.at, status=401)
        self.assertFalse(agent_turns.process_one())

    @override_settings(CHAT_AGENT_URL="http://model.test", CHAT_AGENT_MODEL="test")
    def test_reject_malformed_model_tool_choice_and_unconfigured_provider(self):
        t = self.mention()
        with patch("core.chat_agent.requests.post") as post:
            response = MagicMock(status_code=200)
            response.iter_content.return_value = [b'{"choices":[]}']
            post.return_value.__enter__.return_value = response
            agent_turns.process_one()
        self.assertEqual(self.read(t)["agent_card"]["status"], "failed")
        self.api("POST", f"chat/agent/cards/{t.pk}/retry", {}, self.at)
        with override_settings(CHAT_AGENT_URL=""):
            agent_turns.process_one()
        self.assertIn("尚未配置", self.read(t)["text"])


class ConcurrentReviewTests(ApiMixin, TransactionTestCase):
    def test_simultaneous_votes_and_replays_share_one_effect(self):
        from concurrent.futures import ThreadPoolExecutor
        from threading import Barrier
        if connection.vendor == "sqlite" and connection.creation.is_in_memory_db(connection.settings_dict["NAME"]):
            self.skipTest("Concurrent SQLite writers require the on-disk test database")
        self.pair()
        prompt = uid()
        self.api("POST", "messages", {"id": prompt, "text": "@AI 约周末去面馆"}, self.at)
        with patch("core.chat_agent.call_function", side_effect=[
                {"tool": "new_plan", "target_id": "", "text": "", "citations": []},
                {"title": "吃面", "date": None, "time_note": "周末"}]):
            agent_turns.process_one()
        turn = AgentTurn.objects.get(prompt_id=prompt)
        gate = Barrier(4)
        def vote(token):
            try:
                gate.wait(15)
                return Client().post(f"/api/chat/agent/cards/{turn.pk}/review", {"decision": "approve"},
                    content_type="application/json", headers={"Authorization": "Bearer " + token}).status_code
            finally:
                connections.close_all()
        with ThreadPoolExecutor(max_workers=4) as pool:
            self.assertEqual(list(pool.map(vote, [self.at, self.bt, self.bt, self.at])), [200] * 4)
        turn.refresh_from_db()
        self.assertEqual(turn.status, "applied")
        self.assertEqual(len(set(turn.approved_by)), 2)
        self.assertEqual(Activity.objects.count(), 1)
        self.assertEqual(Activity.objects.get().id, turn.result_id)
