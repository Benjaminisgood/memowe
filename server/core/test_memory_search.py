from unittest.mock import patch

from django.test import TestCase

from .tests import ApiMixin, uid


class MemorySearchTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.activity = self.create_activity(title="下雨那顿晚饭", places=["桂花面馆"],
                                             people=[{"name": "阿宁", "role": "推荐"}])
        self.api("POST", f"activities/{self.activity}/contributions", {"id": uid(), "text": "桂花面馆的汤里有小葱。"}, self.bt)
        self.api("POST", "messages", {"id": uid(), "text": "这个暗号只在聊天里"}, self.at)
        self.npc = self.snapshot(self.at)["activities"][0]["people"][0]["id"]
        self.api("PUT", f"npcs/{self.npc}/note", {"text": "阿宁也推荐栗子冰糕"}, self.bt)
        self.other = self.api("POST", "spaces", {"name": "其他空间"})["token"]
        self.question = "上次阿宁推荐的面馆叫什么？"

    def search(self, question=None, member=None):
        return self.api("POST", "chat/memories/search", {"question": question or self.question}, member or self.at)["sources"]

    def ask(self, refs, member=None, expected=200):
        return self.api("POST", "chat/memories/answer", {"question": self.question, "sources": refs},
                        member or self.at, expected)

    @patch("core.chat_agent.call_function")
    def test_retrieval_scopes_and_answers_with_clickable_sources(self, model):
        hits = self.search()
        self.assertEqual({h["kind"] for h in hits}, {"activity", "place", "person"})
        self.assertTrue(any("桂花面馆" in h["excerpt"] and "阿宁（推荐）" in h["excerpt"] for h in hits))
        self.assertEqual(self.search("栗子冰糕")[0]["kind"], "person")
        self.assertEqual(self.search("暗号"), [])
        self.assertEqual(self.search(member=self.other), [])
        model.assert_not_called()
        place = next(h for h in hits if h["kind"] == "place")
        refs = [{key: place[key] for key in ("key", "version")}]
        self.ask(refs, self.other, 410)
        self.ask(refs, expected=410)
        model.assert_not_called()

    @patch("core.chat_agent.call_function")
    def test_withdrawn_source_is_not_returned_and_shared_card_tracks_original(self, model):
        place = next(h for h in self.search() if h["kind"] == "place")
        body = {"id": uid(), "memory_source_key": place["key"]}
        self.api("POST", "messages", body, self.other, 404)
        self.api("POST", "messages", body, self.bt)
        self.assertEqual(self.snapshot(self.at)["messages"][-1]["memory_source_title"], "桂花面馆")
        self.api("DELETE", f"activities/{self.activity}", token=self.at)
        self.assertEqual(self.search("栗子冰糕"), [])
        self.assertIsNone(self.snapshot(self.bt)["messages"][-1]["memory_source_title"])
        model.assert_not_called()

    def test_shared_exhibit_card_is_scoped_and_retractable(self):
        exhibit = uid()
        self.api("POST", "venues/exhibits", {"id": exhibit, "title": "蛋糕", "description": "两个草莓"}, self.at)
        message = {"id": uid(), "exhibit_id": exhibit}
        self.api("POST", "messages", message, self.other, 404)
        self.api("POST", "messages", message, self.bt)
        self.assertEqual(self.snapshot(self.at)["messages"][-1]["exhibit_id"], exhibit)
        self.api("DELETE", f"messages/{message['id']}", token=self.bt)
        self.assertIsNone(self.snapshot(self.at)["messages"][-1]["exhibit_id"])
        self.api("DELETE", f"venues/exhibits/{exhibit}", token=self.at)
        self.api("POST", "messages", {**message, "id": uid()}, self.bt, 404)
