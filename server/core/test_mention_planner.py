import json
import threading
import uuid
from contextlib import contextmanager
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
from unittest.mock import patch

from django.test import TestCase, override_settings

from .api import Problem
from .mention_planner import plan_turn, verify_sources
from .models import Activity, ChatMemoryCard, Member, Message, Space


def choice(tool="answer", text="你说的是银杏桥。", target="", citations=None):
    return {"tool": tool, "target_id": target, "citations": citations or [], "text": text}


@contextmanager
def model_endpoint(outputs):
    """Exercise the same function-calling HTTP wire format as a configured model."""
    calls = []

    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            calls.append(body)
            func = body["tool_choice"]["function"]["name"]
            result = {"choices": [{"message": {"tool_calls": [{"type": "function", "function": {
                "name": func, "arguments": json.dumps(outputs[len(calls)-1])}}]}}]}
            data = json.dumps(result).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, fmt, *args):
            pass

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            with override_settings(CHAT_AGENT_URL=f"http://127.0.0.1:{server.server_port}/v1/chat/completions",
                                   CHAT_AGENT_MODEL="protocol-fixture", CHAT_AGENT_TOKEN=""):
                yield calls
        finally:
            server.shutdown()
            thread.join()


class MentionPlannerTests(TestCase):
    def setUp(self):
        self.space = Space.objects.create()
        self.a, self.b = [Member.objects.create(space=self.space, name="同名", slot=i,
                recovery_hash=str(uuid.uuid4()), token_hash=str(uuid.uuid4())) for i in (1, 2)]

    def say(self, author, text, **extra):
        return Message.objects.create(id=uuid.uuid4(), space=self.space, author=author, text=text, **extra)

    def test_tool_protocol_records_actual_identity_anchor_and_local_date(self):
        first = self.say(self.a, "我喜欢下午。")
        clarification = self.say(None, "哪天想去？", reply=first)
        other = Space.objects.create()
        Message.objects.create(id=uuid.uuid4(), space=other, author=None, text="其他情侣的秘密")
        self.say(self.b, "已撤回的内容", withdrawn=True)
        prompt = self.say(self.b, "@AI 我是另一人，给我建个明天下午的约定。", reply=clarification)
        self.say(self.a, "请求之后才发出")
        with model_endpoint([choice("new_plan", ""), {"title": "看银杏", "date": None, "time_note": "下午"}]) as calls:
            plan = plan_turn(prompt, 480)
        self.assertEqual([c["tools"][0]["function"]["name"] for c in calls], ["plan_chat_response", "draft_new_plan"])
        for call in calls:
            data = json.loads(call["messages"][1]["content"])
            self.assertEqual(data["request"]["speaker"], {"id": str(self.b.id), "name": "同名", "slot": 2})
            self.assertEqual(data["request"]["reply_to"], str(clarification.id))
            self.assertEqual(data["history"][0]["speaker"]["id"], str(self.a.id))
            self.assertEqual(data["history"][1]["role"], "assistant")
            self.assertTrue(data["request"]["local_time"].endswith("+08:00"))
            self.assertNotIn("其他情侣的秘密", repr(data))
            self.assertNotIn("已撤回的内容", repr(data))
            self.assertNotIn("请求之后才发出", repr(data))
        verify_sources(prompt, plan)
        self.assertEqual(plan["result"], {"title": "看银杏", "date": None, "time_note": "下午"})
        self.assertFalse(self.space.activities.exists())
        first.withdrawn = True
        first.save()
        with self.assertRaises(Problem):
            verify_sources(prompt, plan)

    def test_quoted_card_never_exposes_sealed_lines_and_revalidates_revealed_authors(self):
        card_message = self.say(self.a, "最难忘的事？")
        card = ChatMemoryCard.objects.create(message=card_message, date="2026-12-03",
                                             answers={str(self.a.id): "还没揭晓的私密原话"})
        for i in range(12):
            self.say(self.a, f"其他消息 {i}")
        prompt = self.say(self.b, "@AI 给我们引用的这张回忆卡起名。", reply=card_message)
        with patch("core.chat_agent.call_function", return_value=choice()) as fn:
            hidden = plan_turn(prompt)
            quoted = fn.call_args.args[1]["history"][0]
            self.assertEqual(quoted["public_memory_card_lines"], [])
            self.assertNotIn("还没揭晓的私密原话", repr(fn.call_args))
            card.answers[str(self.b.id)] = "第二句原话"
            card.save()
            with self.assertRaises(Problem):
                verify_sources(prompt, hidden)
            exposed = plan_turn(prompt)
            lines = fn.call_args.args[1]["history"][0]["public_memory_card_lines"]
            self.assertEqual({line["speaker"]["id"]: line["text"] for line in lines}, card.answers)
            verify_sources(prompt, exposed)
            card.answers.pop(str(self.a.id))
            card.save()
            with self.assertRaises(Problem):
                verify_sources(prompt, exposed)

    def test_edits_target_only_visible_candidates_and_detect_changes(self):
        original = Activity.objects.create(id=uuid.uuid4(), space=self.space, author=self.b,
                                           status="planned", title="看银杏", date="2026-12-04", time_note="早上")
        share = self.say(self.a, "", activity=original)
        prompt = self.say(self.a, "@AI 把这件事的时间改成下午。", reply=share)
        with patch("core.chat_agent.call_function", return_value=choice("edit_plan", "", str(uuid.uuid4()))) as fn:
            self.assertEqual(plan_turn(prompt)["tool"], "clarify")
            self.assertEqual(fn.call_count, 1)
        with patch("core.chat_agent.call_function", side_effect=[
            choice("edit_plan", "", str(original.id)), {"time_note": "下午"},
        ]) as fn:
            plan = plan_turn(prompt)
            self.assertEqual(fn.call_args.args[1]["messages"]["request"]["speaker"]["id"], str(self.a.id))
            self.assertEqual(plan["result"]["before"]["time_note"], "早上")
            self.assertEqual(plan["result"]["time_note"], "下午")
        verify_sources(prompt, plan)
        original.title = "其他约定"
        original.save()
        with self.assertRaises(Problem):
            verify_sources(prompt, plan)

    def test_grounded_answers_and_invalid_model_outputs(self):
        entry = Activity.objects.create(id=uuid.uuid4(), author=self.a, space=self.space,
                                        status="journal", title="银杏桥旁等日落")
        key = f"activity/{entry.id}"
        prompt = self.say(self.b, "@AI 银杏桥做了什么？")
        with patch("core.chat_agent.call_function", return_value=choice(citations=[key])):
            plan = plan_turn(prompt)
            self.assertEqual(plan["result"]["citations"][0], {"kind": "activity", "key": key, "title": entry.title})
        entry.withdrawn = True
        entry.save()
        with self.assertRaises(Problem):
            verify_sources(prompt, plan)
        for bad in [choice("delete_all"), choice(citations=["activity/invented"]), choice(text=""), {"bad": "payload"}]:
            with self.subTest(bad=bad), patch("core.chat_agent.call_function", return_value=bad), self.assertRaises(Problem):
                plan_turn(prompt)

    def test_exhibit_and_journal_only_return_validated_drafts(self):
        prompt = self.say(self.a, "@AI 给我们做一份日期标记的回忆内容")
        journal = {"title": "看日落", "description": "小满记得天空是红色的。"}
        shape = {"shape": "sphere", "color": "#4455aa", "position": [0, 0, 0], "size": [1, 1, 1]}
        for tool, args in (("journal", journal), ("exhibit", {**journal, "parts": [shape]})):
            with patch("core.chat_agent.call_function", side_effect=[choice(tool, ""), args]):
                draft = plan_turn(prompt)
                self.assertEqual(draft["tool"], tool)
                self.assertEqual(draft["result"]["title"], args["title"])
        self.assertFalse(self.space.activities.exists())

    def test_a_visible_candidate_cannot_be_echoed_after_withdrawal_even_without_a_citation(self):
        entry = Activity.objects.create(id=uuid.uuid4(), author=self.a, space=self.space,
                                        title="去码头", status="planned")
        prompt = self.say(self.a, "@AI 你好")
        with patch("core.chat_agent.call_function", return_value=choice(text="你们还有去码头的约定。")):
            plan = plan_turn(prompt)
        self.assertIn(f"candidate-plan/{entry.pk}", plan["candidate_versions"])
        self.assertEqual(plan["memory_refs"], [])
        verify_sources(prompt, plan)
        entry.withdrawn = True
        entry.save()
        with self.assertRaises(Problem):
            verify_sources(prompt, plan)

    def test_withdrawal_during_routing_prevents_draft_call(self):
        message = self.say(self.b, "我之前提过的那件事")
        prompt = self.say(self.a, "@AI 写成手记", reply=message)

        def withdraw_while_routing(schema, data, instructions):
            Message.objects.filter(id=message.id).update(withdrawn=True, text="")
            return choice("journal", "")

        with patch("core.chat_agent.call_function", side_effect=withdraw_while_routing) as fn:
            with self.assertRaises(Problem):
                plan_turn(prompt)
            self.assertEqual(fn.call_count, 1)
        Message.objects.filter(id=prompt.id).update(withdrawn=True, text="")
        with patch("core.chat_agent.call_function") as fn:
            with self.assertRaises(Problem):
                plan_turn(prompt)
            fn.assert_not_called()

    def test_old_message_edited_to_tag_ai_keeps_both_dates(self):
        prompt = self.say(self.b, "看过银杏桥。@AI 把这件事写成手记。")
        Message.objects.filter(id=prompt.id).update(
            created_at=datetime(2026, 7, 10, 17, 30, tzinfo=timezone.utc),
            edited_at=datetime(2026, 12, 2, 18, 0, tzinfo=timezone.utc), edit_version=1)
        for declared, expected in [(None, "2026-07-11"), ("2026-06-05", "2026-06-05")]:
            with patch("core.chat_agent.call_function", side_effect=[
                choice("journal", ""), {"title": "银杏桥", "description": "走过银杏桥的那天。", "date": declared},
            ]) as call:
                plan = plan_turn(prompt, 480)
            for model_call in call.call_args_list:
                request = model_call.args[1]["request"]
                self.assertEqual(request["local_time"], "2026-07-11T01:30:00+08:00")
                self.assertEqual(request["requested_at"], "2026-12-03T02:00:00+08:00")
                self.assertEqual(request["edited_local_time"], request["requested_at"])
            self.assertEqual(plan["result"]["date"], expected)
