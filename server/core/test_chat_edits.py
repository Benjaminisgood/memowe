import hashlib
import io
import json
from unittest.mock import patch
from zipfile import ZipFile

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase

from . import glb, agent_turns
from .exhibit_model import build_glb, pack_glb
from .models import Activity, AgentTurn, Message, MuseumExhibit
from .tests import ApiMixin, uid


CAKE = {"shape": "cylinder", "position": [0, 0, 0], "size": [2, 1, 2], "color": "#DEC293"}
BERRY = {"shape": "sphere", "position": [.2, .6, .1], "size": [.2, .25, .2], "color": "#EF3030"}


class ChatEditTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.text = uid()
        self.api("POST", "messages", {"id": self.text, "text": "改周日下午吧"}, self.bt)
        self.api("POST", "messages", {"id": uid(), "text": "另一句没有选择的话"}, self.at)
        self.plan = self.create_activity("2026-12-05", title="看电影", time_note="晚上", status="planned")
        provider = patch("core.chat_agent.call_function")
        self.model = provider.start()
        self.addCleanup(provider.stop)

    def preview(self, tool, target, status=200):
        prompt = uid()
        self.api("POST", "messages", {"id": prompt, "text": "@AI 帮我改一下", "reply_id": self.text}, self.bt)
        turn = AgentTurn.objects.get(prompt_id=prompt)
        draft_provider = self.model.side_effect
        def routed(schema, data, instruction):
            if schema["function"]["name"] == "plan_chat_response":
                return {"tool": tool, "target_id": target, "text": "", "citations": []}
            return draft_provider(schema, data, instruction) if draft_provider else self.model.return_value
        self.model.side_effect = routed
        try:
            agent_turns.process_one()
        finally:
            self.model.side_effect = draft_provider
        turn.refresh_from_db()
        if status != 200:
            self.assertIn(turn.status, ("stale", "failed", "answered"))
            return {}
        self.assertEqual(turn.status, "review")
        return {"turn": turn, **turn.plan["result"]}

    def apply(self, result, status=200):
        turn = result["turn"]
        path = f"chat/agent/cards/{turn.pk}/review"
        for token in [self.bt, self.at]:
            if turn.reply.withdrawn:
                self.api("POST", path, {"decision": "approve"}, token, 404)
                return {}
            self.api("POST", path, {"decision": "approve"}, token)
            turn.refresh_from_db()
        self.assertEqual(turn.status, "applied" if status == 200 else "stale")
        return {"tool": turn.plan.get("tool"), "id": str(turn.result_id)}

    def upload(self, content):
        key = uid()
        response = self.client.post("/api/venues/exhibits", {"id": key, "title": "生日蛋糕",
                    "file": SimpleUploadedFile("cake.glb", content)}, headers={"Authorization": "Bearer " + self.at})
        self.assertEqual(response.status_code, 200)
        return key

    def test_update_original_plan_once_and_publish_actual_changes(self):
        self.model.return_value = {"date": "2026-12-06", "time_note": "下午"}
        draft = self.preview("edit_plan", self.plan)
        schema, context, _ = self.model.call_args.args
        self.assertEqual(schema["function"]["name"], "update_plan")
        self.assertEqual(context["target"], {"title": "看电影", "date": "2026-12-05", "time_note": "晚上"})
        self.assertIn("改周日下午吧", [m["text"] for m in context["messages"]["history"]])
        self.assertEqual(draft["before"]["time_note"], "晚上")
        self.assertEqual(Activity.objects.get(pk=self.plan).time_note, "晚上")
        response = self.apply(draft)
        self.assertEqual(response, {"tool": "edit_plan", "id": self.plan})
        self.assertEqual(response, self.apply(draft))
        state = self.snapshot(self.at)
        self.assertEqual(len(state["activities"]), 1)
        plan = state["activities"][0]
        self.assertEqual((plan["planned_date"], plan["time_note"]), ("2026-12-06", "下午"))
        notices = [m for m in state["messages"] if m["activity_id"] == self.plan]
        self.assertEqual(len(notices), 1)
        self.assertIn("晚上", notices[0]["text"])
        self.assertIn("下午", notices[0]["text"])
        self.api("POST", "messages", {"id": uid(), "text": "我独立写的", "activity_id": self.plan}, self.bt)
        self.api("DELETE", "activities/" + self.plan, token=self.at)
        notice = Message.objects.get(id=notices[0]["id"])
        self.assertTrue(notice.withdrawn)
        self.assertEqual(notice.text, "")
        self.assertTrue(Message.objects.filter(text="我独立写的", withdrawn=False).exists())
        export = self.client.get("/api/export", {"scope": "personal"}, headers={"Authorization": "Bearer " + self.bt})
        with ZipFile(io.BytesIO(b"".join(export.streaming_content))) as archive:
            messages = json.loads(archive.read("memowe.json"))["messages"]
        self.assertNotIn(str(notice.id), [m["id"] for m in messages])
        self.assertIn("我独立写的", [m["text"] for m in messages])
        self.apply(draft, 409)

    def test_stale_or_foreign_changes_leave_card_intact(self):
        self.model.return_value = {"time_note": "下午"}
        outside = self.api("POST", "spaces", {"name": "外人"})["token"]
        foreign_plan = uid()
        self.api("POST", "activities", {"id": foreign_plan, "title": "独立", "status": "planned"}, outside)
        self.preview("edit_plan", foreign_plan, 409)
        self.assertEqual(self.model.call_count, 1)
        draft = self.preview("edit_plan", self.plan)
        self.api("PATCH", "activities/" + self.plan, {"title": "晚场电影"}, self.at)
        self.apply(draft, 409)
        second = self.preview("edit_plan", self.plan)
        self.api("DELETE", "messages/" + self.text, token=self.bt)
        self.apply(second, 409)
        self.assertEqual(Activity.objects.get(pk=self.plan).time_note, "晚上")
        self.assertFalse(Message.objects.filter(activity_id=self.plan, is_edit_notice=True).exists())

    def test_older_generated_exhibit_can_be_edited_in_place_and_conflicting_edits_fail(self):
        key = self.upload(build_glb([CAKE]))
        self.model.return_value = {"parts": [CAKE, BERRY]}
        draft = self.preview("edit_exhibit", key)
        other = self.preview("edit_exhibit", key)
        self.assertEqual(draft["before"]["parts"], [CAKE])
        self.assertIsNone(draft["before"]["base_size"])
        self.apply(draft)
        self.apply(draft)
        self.apply(other, 409)
        artifact = MuseumExhibit.objects.get(pk=key)
        self.assertEqual(artifact.sha256, hashlib.sha256(build_glb([CAKE, BERRY])).hexdigest())
        self.assertEqual(Message.objects.filter(exhibit_id=key).count(), 1)
        self.assertIsNone(artifact.base_content)
        self.api("DELETE", "venues/exhibits/" + key, token=self.at)
        self.assertEqual(Message.objects.get(exhibit_id=key, is_edit_notice=True).text, "")
        self.apply(draft, 409)

    def test_external_geometry_is_kept_across_edits_and_can_be_restored(self):
        doc, blob = glb.chunks(build_glb([CAKE]))
        doc["asset"]["generator"] = "Blender"
        doc["nodes"].append({"children": [0], "translation": [5, 6, 7], "scale": [3, 2, 2]})
        doc["scenes"][0]["nodes"] = [1]
        original = pack_glb(doc, blob)
        key = self.upload(original)
        self.model.return_value = {"parts": [BERRY]}
        draft = self.preview("edit_exhibit", key)
        self.assertEqual(draft["before"]["base_size"], [2, .6667, 1.3333])
        self.assertNotIn("Blender", repr(self.model.call_args))
        self.apply(draft)
        obj = MuseumExhibit.objects.get(pk=key)
        self.assertEqual(bytes(obj.base_content), original)
        updated, merged = glb.chunks(obj.content)
        self.assertEqual(bytes(merged[:len(blob)]), bytes(blob))
        self.assertEqual(updated["nodes"][:2], doc["nodes"])
        self.assertEqual(updated["nodes"][-1]["translation"], [5, 6, 7])
        self.assertEqual(updated["nodes"][-1]["scale"], [3, 3, 3])
        self.model.return_value = {"parts": []}
        self.apply(self.preview("edit_exhibit", key))
        obj.refresh_from_db()
        self.assertEqual(bytes(obj.content), original)

    def test_malformed_dates_and_status_changes_are_rejected(self):
        self.model.return_value = {"date": "2026-02-30"}
        self.preview("edit_plan", self.plan, 502)
        self.model.return_value = {"status": "done"}
        self.preview("edit_plan", self.plan, 502)
        self.api("PATCH", "activities/" + self.plan, {"status": "done"}, self.at)
        self.preview("edit_plan", self.plan, 409)

    def test_target_updated_while_model_is_thinking_discards_preview(self):
        def concurrent_update(*args):
            self.api("PATCH", "activities/" + self.plan, {"time_note": "上午"}, self.at)
            return {"time_note": "下午"}
        self.model.side_effect = concurrent_update
        self.assertNotIn("draft", self.preview("edit_plan", self.plan, 409))
        self.assertFalse(Message.objects.filter(is_edit_notice=True).exists())
