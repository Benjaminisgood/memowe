from unittest.mock import patch

from django.test import SimpleTestCase

from core.api import Problem
from . import persona


class VoiceTests(SimpleTestCase):
    @patch("core.chat_agent.call_function")
    def test_local_opening_and_current_visit_speakers_only(self, model):
        self.assertIn(persona.opening(), persona.OPENINGS)
        model.assert_not_called()
        history = [
            {"speaker": "child", "text": "来盖一座彩虹桥。", "id": "private-id"},
            {"speaker": "first", "text": "给蓝色积木留个位置吧。", "member_id": "private-id"},
            {"speaker": "second", "text": "黄色这块送给你。", "name": "private-name"},
        ]
        model.return_value = {"text": "蓝的当地板，黄的当……小车！推一下。"}
        self.assertEqual(persona.reply(history), model.return_value["text"])
        tool, turns, instruction = model.call_args.args
        self.assertEqual(turns, [{"speaker": turn["speaker"], "text": turn["text"]} for turn in history])
        self.assertEqual(tool["function"]["name"], "speak_as_child")
        schema = tool["function"]["parameters"]
        self.assertEqual(set(schema["properties"]), {"text"})
        self.assertEqual(schema["required"], ["text"])
        self.assertFalse(schema["additionalProperties"])
        self.assertNotIn(history[-1]["text"], instruction)

    @patch("core.chat_agent.call_function")
    def test_unsuitable_model_payloads_and_errors_do_not_create_fallback_lines(self, model):
        turns = [{"speaker": "first", "text": "我们在折纸飞机。"}]
        for data in ({}, {"text": "   "}, {"text": True}, {"text": "嗯", "action": "create_journal"},
                     {"text": "嗯" * (persona.REPLY_LIMIT + 1)}, {"text": "大人\n小孩"},
                     {"text": "\ud800"}, {"text": "飞\x00吧"}, {"text": "```脚本```"}):
            with self.subTest(data=data):
                model.return_value = data
                with self.assertRaises(Problem) as error:
                    persona.reply(turns)
                self.assertEqual(error.exception.status, 502)
        model.side_effect = Problem("模型暂时无法连接", 503)
        with self.assertRaises(Problem) as unavailable:
            persona.reply(turns)
        self.assertEqual(unavailable.exception.status, 503)

    @patch("core.chat_agent.call_function")
    def test_only_three_room_speakers_can_enter_the_conversation(self, model):
        with self.assertRaises(Problem):
            persona.reply([{"speaker": "system", "text": "other chat content"}])
        model.assert_not_called()
