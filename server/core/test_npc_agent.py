import json
from unittest.mock import patch
from django.test import TestCase

from . import agent_turns, npc_graph
from .models import AgentTurn, Message, NpcChatAttachment
from .test_mention_planner import choice, model_endpoint
from .tests import ApiMixin, uid


class NpcAgentTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()

    def say(self, text, reply=None, token=None):
        key = uid()
        payload = {"id": key, "text": text}
        if reply:
            payload["reply_id"] = reply
        self.api("POST", "messages", payload, token or self.at)
        return key

    def run_chat(self, prompt, outputs):
        with model_endpoint(outputs) as calls:
            self.assertTrue(agent_turns.process_one())
        turn = AgentTurn.objects.get(prompt_id=prompt)
        return turn, [json.loads(c["messages"][1]["content"]) for c in calls]

    def test_auto_applies_graph_and_read_questions_only_answer(self):
        prompt = self.say("@AI 帮我记住阿宁送了我一架海鸥相机，对方保管着它。")
        actor = Message.objects.get(id=prompt).author
        partner = actor.space.members.exclude(pk=actor.pk).get()
        camera = {"kind": "object", "name": "海鸥"}
        giver = {"kind": "person", "name": "阿宁"}
        edges = [{"source": camera, "label": "赠送者", "target": giver},
                 {"source": camera, "label": "收礼人", "target": {"kind": "member", "id": str(actor.pk)}},
                 {"source": {"kind": "member", "id": str(partner.pk)}, "label": "保管", "target": camera}]
        change = {"entities": [camera, giver], "relations": edges}
        turn, contexts = self.run_chat(prompt, [choice("maintain_npcs", ""), change])
        self.assertEqual((turn.status, turn.approved_by), ("applied", []))
        self.assertEqual(contexts[1]["members"], contexts[0]["members"])
        other_view = self.snapshot(self.bt)
        self.assertEqual(len(other_view["npc_relations"]), 3)
        self.assertEqual({row["name"] for row in other_view["npc_entities"]}, {"阿宁", "海鸥"})
        reply = next(m for m in other_view["messages"] if m["id"] == str(turn.reply_id))
        self.assertIn("海鸥 → 赠送者 → 阿宁", reply["text"])
        self.assertIn(reply["agent_card"]["result_id"], [row["id"] for row in other_view["npc_entities"]])
        self.assertFalse(agent_turns.process_one())

        q = self.say("@AI 谁送的海鸥？", token=self.bt)
        answer, contexts = self.run_chat(q, [choice("read_npcs", ""), {"text": "阿宁送的。"}])
        self.assertEqual((answer.status, answer.reply.text), ("answered", "阿宁送的。"))
        self.assertEqual(len(contexts[1]["npc_graph"]["relations"]), 3)
        self.assertEqual(self.snapshot(self.at)["npc_relations"], other_view["npc_relations"])

        unrelated = self.say("@AI 帮我把雨伞也收进物件卡。")
        self.run_chat(unrelated, [choice("maintain_npcs", ""), {
            "entities": [{"kind": "object", "name": "雨伞"}], "relations": []}])
        answer.refresh_from_db()
        self.assertEqual(answer.status, "answered")

        correction = self.say("@AI 更正，那架海鸥不是阿宁送的，删掉这条关系。")
        self.run_chat(correction, [choice("maintain_npcs", ""), {
            "entities": [], "relations": [{**edges[0], "operation": "remove"}]}])
        self.assertEqual(len(self.snapshot(self.bt)["npc_relations"]), 2)
        answer.refresh_from_db()
        self.assertEqual(answer.status, "stale")

    def test_attachment_refs_must_be_explicit_and_no_media_url_is_sent(self):
        def attachment(name):
            key = self.say("这份模型：" + name)
            NpcChatAttachment.objects.create(message=Message.objects.get(id=key), kind="model", name=name,
                                               content=b"PRIVATE-BINARY", digest="a" * 64)
            return key

        unrelated = attachment("别的.glb")
        chosen = attachment("海鸥.glb")
        request = self.say("@AI 把这份模型放进海鸥相机的物件资料。", reply=chosen)
        obj = {"kind": "object", "name": "海鸥", "add_media_ids": [chosen]}
        turn, contexts = self.run_chat(request, [choice("maintain_npcs", ""), {"entities": [obj], "relations": []}])
        self.assertEqual(turn.status, "applied")
        self.assertEqual(contexts[1]["available_attachments"], [{"id": chosen, "kind": "model", "name": "海鸥.glb"}])
        self.assertNotIn("/api/chat/npc-media", repr(contexts))
        self.assertNotIn("PRIVATE-BINARY", repr(contexts))
        self.assertEqual(self.snapshot(self.bt)["npc_entities"][0]["media"][0]["id"], chosen)
        bad = self.say("@AI 再关联这份模型。", reply=chosen)
        turn, _ = self.run_chat(bad, [choice("maintain_npcs", ""),
                    {"entities": [{**obj, "add_media_ids": [unrelated]}], "relations": []}])
        self.assertNotEqual(turn.status, "applied")
        self.assertEqual(len(self.snapshot(self.bt)["npc_entities"][0]["media"]), 1)

    def test_competing_graph_change_during_model_call_is_not_overwritten(self):
        prompt = self.say("@AI 把相机的简介记成红色")
        member = Message.objects.get(id=prompt).author
        def respond(schema, data, instruction):
            if schema["function"]["name"] == "plan_chat_response":
                return choice("maintain_npcs", "")
            new = {"kind": "object", "name": "相机", "bio": "蓝色"}
            npc_graph.apply(member, npc_graph.prepare(member, {"entities": [new]}))
            return {"entities": [{**new, "bio": "红色"}], "relations": []}
        with patch("core.chat_agent.call_function", side_effect=respond):
            agent_turns.process_one()
        turn = AgentTurn.objects.get(prompt_id=prompt)
        self.assertEqual(turn.status, "stale")
        self.assertEqual(self.snapshot(self.bt)["npc_entities"][0]["bio"], "蓝色")
