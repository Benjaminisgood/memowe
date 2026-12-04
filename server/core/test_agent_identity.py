from unittest.mock import patch

from django.test import TestCase

from .agent_identity import is_mentioned
from .mention_planner import plan_turn
from .models import AgentTurn, Message
from .tests import ApiMixin, uid


class AgentIdentityTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()

    def rename(self, token, name, expected=200):
        return self.api("PUT", "chat/agent/name", {"name": name}, token, expected)

    def test_name_is_shared_and_versioned_only_in_own_space(self):
        before = self.snapshot(self.at)
        peer_before = self.snapshot(self.bt)
        self.assertEqual(before["agent_name"], "AI")
        self.rename(None, "别的名字", 401)
        outsider = self.api("POST", "spaces", {"name": "其他情侣"})["token"]
        self.rename(outsider, "另一个小星球")
        self.assertEqual(self.snapshot(self.bt)["version"], peer_before["version"])
        self.assertEqual(self.snapshot(self.at)["version"], before["version"])
        self.assertEqual(self.rename(self.bt, " 星[舟]+ "), {"agent_name": "星[舟]+"})
        after = self.snapshot(self.at)
        self.assertEqual(after["agent_name"], "星[舟]+")
        self.assertNotEqual(after["version"], before["version"])
        self.assertEqual(self.snapshot(outsider)["agent_name"], "另一个小星球")
        self.rename(self.at, "星[舟]+")
        self.assertEqual(self.snapshot(self.at)["version"], after["version"])
        self.rename(self.at, "下一站")
        self.assertEqual(self.snapshot(self.bt)["agent_name"], "下一站")

    def test_bad_names_do_not_change_the_active_mention(self):
        for name in ("  ", "@" , "Ａ＠Ｉ", "来\n访", "AI\n", "角色\u202e", "x" * 25):
            with self.subTest(name=name):
                self.rename(self.at, name, 400)
        self.assertEqual(self.snapshot(self.bt)["agent_name"], "AI")

    def test_literal_mentions_skip_similar_words_and_mail_accept_fullwidth_and_bare(self):
        name = "小舟[1]+"
        for text in ("请@小舟[1]+写下今天", "＠小舟［１］＋ 帮忙", "@Ai, thanks", "@ 帮我记录", "@AI。", "@AI."):
            self.assertTrue(is_mentioned(text, name), text)
        for text in ("这是 foo@AI.com", "@air", "user+test@小舟[1]+.cn", "@小舟1", "@小舟[1]+name",
                     "另一位@小舟[2]+", "@@ai", "小舟[1]+"):
            self.assertFalse(is_mentioned(text, name), text)

    def test_rename_keeps_old_prompt_and_answer_identities_and_new_model_knows_its_name(self):
        self.rename(self.at, "银杏")
        earlier, later = uid(), uid()
        self.api("POST", "messages", {"id": earlier, "text": "@银杏 你好"}, self.at)
        original_reply = AgentTurn.objects.get(prompt_id=earlier).reply_id
        self.rename(self.bt, "小铆钉")
        self.api("POST", "messages", {"id": uid(), "text": "@银杏 这是之前的称呼"}, self.at)
        self.api("POST", "messages", {"id": later, "text": "@小铆钉 你叫什么？"}, self.bt)
        self.api("POST", "messages", {"id": uid(), "text": "＠ＡＩ 你好"}, self.bt)
        self.assertEqual(AgentTurn.objects.count(), 3)
        self.assertEqual(AgentTurn.objects.get(prompt_id=earlier).reply_id, original_reply)
        self.assertEqual(Message.objects.get(id=earlier).text, "@银杏 你好")
        with patch("core.chat_agent.call_function", return_value={
            "tool": "answer", "text": "我叫小铆钉。", "citations": [], "target_id": "",
        }) as call:
            plan_turn(Message.objects.get(id=later))
        context = call.call_args.args[1]
        self.assertEqual(context["assistant"]["name"], "小铆钉")
        self.assertEqual(context["request"]["speaker"]["name"], "阿橙")
        self.assertTrue(any(m["role"] == "assistant" and m["speaker"]["name"] == "小铆钉" for m in context["history"]))
