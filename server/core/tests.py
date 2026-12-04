import io
import json
import tempfile
import uuid

from asgiref.sync import async_to_sync
from asgiref.testing import ApplicationCommunicator
from channels.db import database_sync_to_async
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, TransactionTestCase
from PIL import Image

from memowe.asgi import application


def uid():
    return str(uuid.uuid4())


class ApiMixin:
    def api(self, method, path, body=None, token=None, expected=200):
        headers = {"Authorization": f"Bearer {token}"} if token else {}
        answer = self.client.generic(method, "/api/" + path, json.dumps(body or {}),
                                     content_type="application/json", headers=headers)
        self.assertEqual(answer.status_code, expected, answer.getvalue()[:500] if answer.status_code != expected else "")
        return answer.json()

    def pair(self):
        self.a = self.api("POST", "spaces", {"name": "阿蓝"})
        self.b = self.api("POST", "join", {"name": "阿橙", "invite": self.a["invite"]})
        self.at, self.bt = self.a["token"], self.b["token"]

    def create_activity(self, when="2026-05-01", **kwargs):
        body = {"id": uid(), "title": "公园散步", "date": when, "status": "done", **kwargs}
        self.api("POST", "activities", body, self.at)
        return body["id"]

    def snapshot(self, token):
        return self.api("GET", "state", token=token)


class CoreTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()

    def test_seats_and_secrets(self):
        snap = self.snapshot(self.at)
        self.assertIsNone(snap["invite"])
        self.assertEqual(len(snap["members"]), 2)
        self.assertNotEqual(self.a["recovery"], self.b["recovery"])
        self.api("POST", "join", {"name": "第三人", "invite": self.a["invite"]}, expected=404)
        self.api("GET", "state", expected=401)
        self.api("GET", "state", token=self.a["recovery"], expected=401)
        restored = self.api("POST", "recover", {"recovery": self.a["recovery"]})
        self.api("GET", "state", token=self.at, expected=401)
        self.assertEqual(self.snapshot(restored["token"])["me"], snap["me"])
        self.api("POST", "recover", {"recovery": self.a["recovery"]}, expected=404)
        self.api("POST", "disconnect", token=self.bt)
        self.api("GET", "state", token=restored["token"], expected=401)
        self.api("POST", "recover", {"recovery": restored["recovery"]}, expected=404)
        self.api("POST", "messages", {"id": uid(), "text": "旧设备"}, self.bt, expected=401)

    def test_state_revision_observes_changes_in_multiple_processes(self):
        from artmedia.models import ArtTask
        from django.db import connection
        from django.test.utils import CaptureQueriesContext

        version = self.snapshot(self.at)["version"]
        with CaptureQueriesContext(connection) as captured:
            same = self.api("GET", "state?since=" + version, token=self.at)
        self.assertEqual(same, {"unchanged": True, "version": version})
        self.assertFalse(any("core_message" in query["sql"] for query in captured))
        self.assertFalse(any("core_contribution" in query["sql"] for query in captured))
        ArtTask.objects.filter(kind="resident").update(status="running")
        updated = self.api("GET", "state?since=" + version, token=self.at)
        self.assertNotEqual(updated["version"], version)
        self.api("POST", "recover", {"recovery": self.b["recovery"]})
        changed = self.api("GET", "state?since=" + updated["version"], token=self.at)
        self.assertNotEqual(changed["version"], updated["version"])
        msg = {"id": uid(), "text": "将撤回"}
        self.api("POST", "messages", msg, self.at)
        added = self.api("GET", "state?since=" + changed["version"], token=self.at)
        self.api("DELETE", f'messages/{msg["id"]}', token=self.at)
        withdrawn = self.api("GET", "state?since=" + added["version"], token=self.at)
        self.assertTrue(withdrawn["messages"][0]["withdrawn"])

    def test_shared_anniversary_yearly_and_retraction(self):
        before = self.snapshot(self.bt)["version"]
        item = {"id": uid(), "title": "初见", "date": "2028-02-29", "annual": True}
        self.api("POST", "anniversaries", item, self.at)
        self.api("POST", "anniversaries", item, self.at)
        snapshot = self.api("GET", "state?since=" + before, token=self.bt)
        self.assertEqual(snapshot["anniversaries"], [item])
        route = "anniversaries/" + item["id"]
        self.api("PATCH", route, {"annual": False, "title": "我们的第一次远足"}, self.bt)
        self.assertFalse(self.snapshot(self.at)["anniversaries"][0]["annual"])
        self.api("PATCH", route, {"date": "2027-02-29"}, self.at, expected=400)
        outsider = self.api("POST", "spaces", {"name": "外部成员"})["token"]
        self.api("DELETE", route, token=outsider, expected=404)
        self.api("DELETE", route, token=self.bt)
        self.api("DELETE", route, token=self.bt)
        self.api("POST", "anniversaries", item, self.at)
        self.assertEqual(self.snapshot(self.at)["anniversaries"], [])

    def test_collected_chat_and_retry(self):
        msg = {"id": uid(), "text": "下次去看海"}
        self.api("POST", "messages", msg, self.at)
        self.api("POST", "messages", msg, self.at)
        self.api("POST", "messages", {"id": uid(), "text": "好", "reply_id": msg["id"]}, self.bt)
        activity = self.create_activity(source_id=msg["id"])
        self.api("POST", "messages", {"id": uid(), "activity_id": activity}, self.bt)
        snap = self.snapshot(self.bt)
        self.assertEqual(len(snap["messages"]), 3)
        self.assertEqual(snap["messages"][1]["reply_id"], msg["id"])
        self.assertEqual(snap["activities"][0]["source_id"], msg["id"])
        self.api("DELETE", f'messages/{msg["id"]}', token=self.bt, expected=403)
        self.api("DELETE", f'messages/{msg["id"]}', token=self.at)
        snap = self.snapshot(self.bt)
        self.assertEqual(snap["messages"][0]["text"], "")
        self.assertIsNone(snap["activities"][0]["source_id"])
        self.api("DELETE", "activities/" + activity, token=self.bt, expected=403)
        self.api("DELETE", "activities/" + activity, token=self.at)
        snap = self.snapshot(self.bt)
        self.assertEqual(snap["activities"], [])
        self.assertTrue(snap["messages"][2]["activity_withdrawn"])

    def test_plan_footprints_and_linked_revisit(self):
        person = {"name": "阿宁", "role": "推荐"}
        activity = self.create_activity("2026-05-05", status="planned", places=["杭州", "上海"], people=[person])
        route = "activities/" + activity
        self.api("POST", route + "/visits", {"place": "杭州"}, self.at, expected=400)
        self.api("PATCH", route, {"status": "done", "date": "2026-05-09"}, self.bt)
        self.api("POST", route + "/visits", {"place": "杭州"}, self.at)
        self.api("POST", route + "/visits", {"place": "上海"}, self.bt)
        self.api("POST", route + "/visits", {"place": "杭州"}, self.at)
        before = self.snapshot(self.bt)["activities"][0]
        self.assertEqual(before["planned_date"], "2026-05-05")
        self.assertEqual(before["actual_date"], "2026-05-09")
        self.assertEqual(len(before["visits"]), 2)
        self.assertEqual(before["people"][0]["role"], "推荐")
        self.create_activity("2026-06-19", places=["杭州"], parent_id=activity, people=[person])
        after = self.snapshot(self.at)
        self.assertEqual(after["activities"][1]["parent_id"], activity)
        self.assertEqual(after["activities"][1]["people"][0]["id"], before["people"][0]["id"])
        self.api("PATCH", route, {"places": ["上海"]}, self.at)
        self.assertEqual(len(self.snapshot(self.bt)["activities"][0]["visits"]), 1)

    def test_rewards_scene_and_redemption(self):
        first = self.create_activity()
        self.create_activity()
        self.create_activity("2026-05-02")
        self.create_activity("2026-05-03")
        route = "activities/" + first + "/contributions"
        msg = {"id": uid(), "text": "今天阳光暖"}
        self.api("POST", route, msg, self.bt)
        self.api("POST", route, msg, self.bt)
        self.api("POST", route, {"id": uid(), "text": "下回继续"}, self.at)
        state = self.snapshot(self.bt)
        self.assertEqual(state["wallet"]["coins"], 0)
        self.assertEqual(state["wallet"]["growth"], 1)
        self.assertEqual(state["wallet"]["decorations"], [])
        self.assertEqual(self.snapshot(self.at)["wallet"]["coins"], 3)
        self.assertEqual([a["subject_id"] for a in state["art"] if a["kind"] == "scene"], [first])
        buy = {"id": uid(), "item": "wood_frame"}
        self.api("POST", "wallet/redeem", buy, self.at)
        self.api("POST", "wallet/redeem", buy, self.bt)
        self.api("POST", "wallet/redeem", {"id": uid(), "item": "double_frame"}, self.bt, expected=409)
        self.api("DELETE", route + "/" + msg["id"], token=self.bt)
        self.api("PATCH", "activities/" + first, {"date": "2026-11-25"}, self.at)
        state = self.snapshot(self.bt)
        self.assertEqual(state["wallet"]["coins"], 0)
        self.assertEqual(state["wallet"]["growth"], 1)
        self.assertEqual(state["wallet"]["decorations"], ["wood_frame"])
        self.assertEqual(sum(state["wallet"]["balances"].values()), 0)
        self.assertFalse(any(a["kind"] == "scene" for a in state["art"]))

    def test_photo_visibility_tracks_shared_references(self):
        with tempfile.TemporaryDirectory() as tmp, self.settings(MEDIA_ROOT=tmp):
            data = io.BytesIO()
            Image.new("RGB", (4, 4), "green").save(data, format="PNG")
            asset = self.client.post("/api/assets", {
                "file": SimpleUploadedFile("photo.png", data.getvalue(), "image/png"), "kind": "photo"
            }, headers={"Authorization": "Bearer " + self.at})
            self.assertEqual(asset.status_code, 201, asset.content)
            key = asset.json()["id"]
            self.api("GET", "assets/" + key, token=self.bt, expected=404)
            self.api("POST", "messages", {"id": uid(), "asset_id": key}, self.bt, expected=404)
            msg_id = uid()
            self.api("POST", "messages", {"id": msg_id, "asset_id": key}, self.at)
            fetched = self.client.get("/api/assets/" + key, headers={"Authorization": "Bearer " + self.bt})
            self.assertEqual(fetched.status_code, 200)
            self.assertTrue(b"".join(fetched.streaming_content))
            self.api("DELETE", "messages/" + msg_id, token=self.at)
            self.api("GET", "assets/" + key, token=self.bt, expected=404)

    def test_cross_space_references(self):
        stranger = self.api("POST", "spaces", {"name": "第三人"})["token"]
        msg = {"id": uid(), "text": "只在故地"}
        self.api("POST", "messages", msg, self.at)
        activity = self.create_activity(source_id=msg["id"])
        self.api("POST", "messages", {"id": uid(), "reply_id": msg["id"], "text": "?"}, stranger, expected=404)
        self.api("POST", "messages", {"id": uid(), "activity_id": activity}, stranger, expected=404)
        self.api("POST", "activities", {"id": uid(), "title": "异空间", "status": "planned",
                                      "source_id": msg["id"]}, stranger, expected=404)
        self.api("POST", "activities/" + activity + "/contributions", {"id": uid(), "text": "?"}, stranger, expected=404)
        self.assertEqual(self.snapshot(stranger)["messages"], [])


class SocketTests(ApiMixin, TransactionTestCase):
    def test_socket_event_and_immediate_revoke(self):
        self.pair()

        async def scenario():
            scope = {"type": "websocket", "path": "/api/ws", "headers": [(b"authorization", ("Bearer " + self.at).encode())]}
            socket = ApplicationCommunicator(application, scope)
            await socket.send_input({"type": "websocket.connect"})
            self.assertEqual((await socket.receive_output())["type"], "websocket.accept")
            self.assertIn("state_changed", (await socket.receive_output())["text"])
            await database_sync_to_async(self.api)("POST", "messages", {"id": uid(), "text": "实时"}, self.bt)
            self.assertIn("state_changed", (await socket.receive_output())["text"])
            await database_sync_to_async(self.api)("POST", "recover", {"recovery": self.a["recovery"]})
            self.assertEqual((await socket.receive_output())["code"], 4401)
            await socket.send_input({"type": "websocket.disconnect", "code": 1000})
            await socket.wait()

        async_to_sync(scenario)()


class ConcurrentWrites(ApiMixin, TransactionTestCase):
    def test_pair_and_wallet_serialize(self):
        from concurrent.futures import ThreadPoolExecutor
        from threading import Barrier

        from django.db import connection, connections

        if connection.vendor == "sqlite" and "memory" in str(connection.settings_dict["NAME"]):
            self.skipTest("Use MEMOWE_SQLITE_TEST_PATH for SQLite file locking or run on PostgreSQL")

        def submit_twice(path, requests):
            gate = Barrier(2)

            def submit(entry):
                from django.test import Client
                payload, token = entry
                gate.wait(timeout=5)
                try:
                    response = Client().post("/api/" + path, payload, content_type="application/json",
                                             headers={"Authorization": "Bearer " + token})
                    return response.status_code
                finally:
                    connections.close_all()

            with ThreadPoolExecutor(max_workers=2) as pool:
                return sorted(pool.map(submit, requests))

        host = self.api("POST", "spaces", {"name": "东"})
        join_data = {"name": "西", "invite": host["invite"]}
        self.assertEqual(submit_twice("join", [(join_data, ""), (join_data, "")]), [200, 404])
        self.at = host["token"]
        for day in (1, 2, 3):
            self.create_activity(f"2026-06-{day:02d}")
        requests = [({"item": item, "id": uid()}, self.at) for item in ["wood_frame", "double_frame"]]
        self.assertEqual(submit_twice("wallet/redeem", requests), [200, 409])
        self.assertEqual(self.snapshot(self.at)["wallet"]["coins"], 0)


class PrivacyAndPushTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()

    def download_archive(self, scope, token, request_id=""):
        from zipfile import ZipFile
        response = self.client.get("/api/export", {"scope": scope, "request_id": request_id},
                                   headers={"Authorization": "Bearer " + token})
        self.assertEqual(response.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(response.streaming_content))) as zf:
            self.assertIn("回忆.txt", zf.namelist())
            return json.loads(zf.read("memowe.json"))

    def test_shared_export_consent_and_changes(self):
        self.api("POST", "messages", {"id": uid(), "text": "甲的原话"}, self.at)
        other = {"id": uid(), "text": "乙的原话"}
        self.api("POST", "messages", other, self.bt)
        personal = self.download_archive("personal", self.at)
        self.assertEqual([m["text"] for m in personal["messages"]], ["甲的原话"])
        request_id = self.api("POST", "export/requests", token=self.at)["id"]
        self.assertEqual(self.snapshot(self.bt)["export_requests"][0]["status"], "pending")
        self.api("GET", "export?scope=shared&request_id=" + request_id, token=self.at, expected=403)
        self.api("POST", f"export/requests/{request_id}/approve", token=self.at, expected=403)
        self.api("POST", f"export/requests/{request_id}/approve", token=self.bt)
        self.assertEqual(len(self.download_archive("shared", self.at, request_id)["messages"]), 2)
        self.api("DELETE", f'messages/{other["id"]}', token=self.bt)
        self.api("GET", "export?scope=shared&request_id=" + request_id, token=self.at, expected=403)

    def test_personal_materials_remain_exportable_after_unpairing(self):
        from zipfile import ZipFile
        self.api("POST", "messages", {"id": uid(), "text": "自己留下的草稿"}, self.at)
        self.api("POST", "messages", {"id": uid(), "text": "另一个人的内容"}, self.bt)
        self.api("POST", "disconnect", token=self.bt)
        result = self.client.post("/api/export/personal-recovery", {"recovery": self.a["recovery"]},
                                  content_type="application/json")
        self.assertEqual(result.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(result.streaming_content))) as archive:
            manifest = json.loads(archive.read("memowe.json"))
        self.assertEqual([m["text"] for m in manifest["messages"]], ["自己留下的草稿"])
        self.api("POST", "recover", {"recovery": self.a["recovery"]}, expected=404)

    def test_push_queue_targets_recipient_and_has_generic_payload(self):
        from unittest.mock import patch
        import httpx
        from .models import Device, PushJob
        from .push import BODY, process_one

        self.api("POST", "devices", {"platform": "android", "provider": "gateway", "token": "receiver"}, self.bt)
        self.api("POST", "devices", {"platform": "android", "provider": "gateway", "token": "sender"}, self.at)
        note = {"id": uid(), "text": "私密文字"}
        self.api("POST", "messages", note, self.at)
        self.api("POST", "messages", note, self.at)
        self.assertEqual(PushJob.objects.count(), 1)
        self.assertEqual(PushJob.objects.get().device.token, "receiver")
        with patch.dict("os.environ", {}, clear=True):
            self.assertFalse(process_one())
        with patch.dict("os.environ", {"MEMOWE_PUSH_GATEWAY_URL": "http://test.local/push",
                                       "MEMOWE_PUSH_GATEWAY_TOKEN": "test-key"}):
            with patch("core.push.httpx.post", return_value=httpx.Response(200)) as post:
                self.assertTrue(process_one())
                body = post.call_args.kwargs["json"]
                self.assertEqual(body, {"token": "receiver", "platform": "android", "title": "Memowe", "body": BODY})
        self.assertEqual(PushJob.objects.get().status, "accepted")
        self.api("POST", "recover", {"recovery": self.b["recovery"]})
        self.assertFalse(Device.objects.filter(token="receiver").exists())

    def test_device_revocation_proof_cannot_unregister_the_next_owner(self):
        from .models import Device
        device = {"platform": "android", "provider": "fcm", "token": "same-phone"}
        old = {**device, "revocation_key": "a" * 36}
        current = {**device, "revocation_key": "b" * 36}
        self.api("POST", "devices", old, self.at)
        self.api("POST", "devices", current, self.at)
        self.api("POST", "devices/revoke", old)
        self.assertEqual(Device.objects.count(), 1)
        self.api("POST", "devices/revoke", current)
        self.assertFalse(Device.objects.exists())
        self.api("POST", "devices", {**device, "revocation_key": "c" * 36}, self.bt)
        self.api("POST", "devices/revoke", current)
        self.assertEqual(Device.objects.get().member.name, "阿橙")
        self.api("GET", "state", token=old["revocation_key"], expected=401)

    def test_native_provider_protocols(self):
        import os
        from types import SimpleNamespace
        from unittest.mock import Mock, patch
        import httpx
        from .push import send
        client = Mock()
        client.post.return_value = httpx.Response(410, json={"reason": "Unregistered"})
        keys = {"MEMOWE_APNS_KEY_FILE": "test.p8", "MEMOWE_APNS_TEAM_ID": "T", "MEMOWE_APNS_KEY_ID": "K",
                "MEMOWE_APNS_TOPIC": "app.memowe", "MEMOWE_APNS_SANDBOX": "1"}
        with patch.dict(os.environ, keys), patch("core.push.apns_auth", return_value="jwt"), patch("core.push.apns_client", return_value=client):
            self.assertEqual(send(SimpleNamespace(provider="apns", token="fake-token")), "unregistered")
            self.assertEqual(client.post.call_args.args[0], "https://api.sandbox.push.apple.com/3/device/fake-token")
            self.assertEqual(client.post.call_args.kwargs["headers"]["apns-push-type"], "alert")
        with patch.dict(os.environ, {"MEMOWE_FCM_PROJECT": "test-project"}), patch(
            "core.push.cloud_credentials", return_value=SimpleNamespace(valid=True, token="oauth")
        ), patch("core.push.httpx.post", return_value=httpx.Response(200)) as post:
            self.assertEqual(send(SimpleNamespace(provider="fcm", token="d")), "accepted")
            self.assertEqual(post.call_args.args[0], "https://fcm.googleapis.com/v1/projects/test-project/messages:send")
            self.assertEqual(post.call_args.kwargs["json"]["message"]["token"], "d")
