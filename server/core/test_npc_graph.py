import io
import json
import uuid
from importlib import import_module
from types import SimpleNamespace
from unittest.mock import patch
from zipfile import ZipFile

from django.apps import apps
from django.db import connection
from django.test import TestCase

from . import npc_graph
from .api import Problem
from .models import Activity, Member, Message, NpcChatAttachment, NpcRelation
from .tests import ApiMixin, uid


class NpcGraphTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.me = Member.objects.get(slot=1)
        self.space = self.me.space
        self.partner = self.space.members.get(slot=2)

    def change(self, entities=(), relations=(), media=()):
        data = {"entities": list(entities), "relations": list(relations)}
        draft = npc_graph.prepare(self.me, data, media)
        return npc_graph.apply(self.me, draft, media)

    def archive(self, token, params):
        response = self.client.get("/api/export", params, headers={"Authorization": "Bearer " + token})
        self.assertEqual(response.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(response.streaming_content))) as archive:
            return json.loads(archive.read("memowe.json"))

    def test_activity_person_migration_keeps_ids_and_hidden_sources_hidden(self):
        def old_activity(name, hidden):
            key = str(uuid.uuid5(self.space.pk, name))
            Activity.objects.create(pk=uid(), space=self.space, author=self.me, title="旧约定", status="planned",
                                    withdrawn=hidden, people=[{"id": key, "name": name, "role": "推荐"}])
            return key
        keep = old_activity("阿宁", False)
        old_activity("已撤回", True)
        migrate = import_module("core.migrations.0025_npc_graph").migrate_shared_people
        editor = SimpleNamespace(connection=connection)
        migrate(apps, editor)
        migrate(apps, editor)
        self.assertEqual([(row["name"], row["id"]) for row in self.snapshot(self.at)["npc_entities"]], [("阿宁", keep)])

    def test_rename_legacy_person_preserves_activities_notes_and_independent_graph(self):
        old = {"name": "阿宁", "role": "推荐"}
        activity = self.create_activity(people=[old])
        key = self.snapshot(self.at)["activities"][0]["people"][0]["id"]
        self.api("PUT", f"npcs/{key}/note", {"text": "最爱杏仁酥"}, self.bt)
        self.change([{"id": key, "kind": "person", "new_name": "宁阿姨"}])
        state = self.snapshot(self.at)
        self.assertEqual(state["activities"][0]["people"], [{**old, "name": "宁阿姨", "id": key}])
        self.assertEqual(state["npc_notes"][0]["npc_name"], "宁阿姨")
        with self.assertRaises(npc_graph.Clarification):
            self.change([{"id": key, "kind": "person", "operation": "remove"}])
        other = self.create_activity(people=[old, {"name": "宁阿姨", "role": "同行"}])
        state = self.snapshot(self.at)
        newer = next(a for a in state["activities"] if a["id"] == other)
        self.assertNotEqual(newer["people"][0]["id"], key)
        self.assertEqual(newer["people"][1]["id"], key)
        self.api("DELETE", f"activities/{activity}", token=self.at)
        self.api("DELETE", f"activities/{other}", token=self.at)
        state = self.snapshot(self.bt)
        self.assertEqual([r["id"] for r in state["npc_entities"]], [key])
        self.assertEqual([r["text"] for r in state["npc_notes"]], ["最爱杏仁酥"])

    def test_all_endpoint_kinds_cycles_multiple_roles_retries_and_cascades(self):
        # Identical display names across categories resolve to their respective IDs.
        obj, person = ({"kind": kind, "name": "小白"} for kind in ("object", "person"))
        me, partner = ({"kind": "member", "id": str(m.pk)} for m in (self.me, self.partner))
        def edge(source, label, target):
            return {"source": source, "label": label, "target": target}
        edges = [edge(me, "共同拥有", obj), edge(partner, "共同拥有", obj), edge(obj, "来自", person),
                 edge(person, "赠予", me), edge(person, "认识", me), edge(me, "伴侣", partner)]
        before = self.change([person, obj], edges)
        self.assertEqual(before, self.change([person, obj], edges))
        self.assertEqual(len(before["npc_relations"]), 6)
        dropped = self.change(relations=[{**edges[4], "operation": "remove"}])
        self.assertEqual(len(dropped["npc_relations"]), 5)
        after = self.change([{**obj, "operation": "remove"}])
        self.assertEqual([row["name"] for row in after["npc_entities"]], ["小白"])
        self.assertEqual({r["label"] for r in after["npc_relations"]}, {"伴侣", "赠予"})
        self.assertEqual(len(self.snapshot(self.bt)["members"]), 2)

    def test_stale_foreign_and_invalid_final_op_do_not_partially_write(self):
        beta = self.api("POST", "spaces", {"name": "外部成员"})
        outsider = self.snapshot(beta["token"])["me"]["id"]
        item = {"kind": "object", "name": "旧相机"}
        draft = npc_graph.prepare(self.me, {"entities": [item]})
        self.change([{"kind": "object", "name": "台灯"}])
        with self.assertRaises(Problem):
            npc_graph.apply(self.me, draft)
        foreign = {"source": item, "target": {"kind": "member", "id": outsider}, "label": "属于"}
        with self.assertRaises(Problem):
            self.change([item], [foreign])
        with self.assertRaises(Problem):
            self.change([{**item, "id": outsider}])
        local = {**foreign, "target": {"kind": "member", "id": str(self.me.id)}}
        with patch.object(NpcRelation.objects, "get_or_create", side_effect=RuntimeError):
            with self.assertRaises(RuntimeError):
                self.change([item], [local])
        for invalid in ["bad\x00label", "\udfff"]:
            with self.assertRaises(Problem):
                self.change([{**item, "name": invalid}])
        self.assertEqual([r["name"] for r in self.snapshot(self.bt)["npc_entities"]], ["台灯"])

    def test_explicit_media_withdrawals_shared_and_personal_archive_scope(self):
        msg = Message.objects.create(id=uid(), author=self.me, space=self.space, text="我们的相机")
        media = NpcChatAttachment.objects.create(message=msg, kind="model", name="相机.glb", content=b"example")
        key = str(media.pk)
        item = {"name": "相机", "kind": "object", "add_media_ids": [key]}
        with self.assertRaises(npc_graph.Clarification):
            self.change([item])
        outside = self.api("POST", "spaces", {"name": "外部成员"})
        other = Member.objects.get(pk=self.snapshot(outside["token"])["me"]["id"])
        with self.assertRaises(Problem):
            npc_graph.prepare(other, {"entities": [item]}, allowed_media_ids=[key])
        state = self.change([item], media=[key])
        self.assertEqual(state["npc_entities"][0]["media"][0]["url"], "/api/chat/npc-media/" + key)
        export = self.api("POST", "export/requests", {}, self.at)
        self.api("POST", f"export/requests/{export['id']}/approve", {}, self.bt)
        shared = self.archive(self.at, {"scope": "shared", "request_id": export["id"]})
        self.assertEqual(shared["npc_entities"], state["npc_entities"])
        self.assertNotIn("npc_entities", self.archive(self.bt, {"scope": "personal"}))
        self.api("DELETE", f"messages/{msg.id}", token=self.at)
        self.assertEqual(self.snapshot(self.bt)["npc_entities"][0]["media"], [])
        with self.assertRaises(Problem):
            self.change([item], media=[key])
