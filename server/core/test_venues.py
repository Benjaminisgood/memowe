import hashlib
import io
import json
from concurrent.futures import ThreadPoolExecutor
from threading import Barrier
from zipfile import ZipFile

from django.core.files.uploadedfile import SimpleUploadedFile
from django.db import connection, connections
from django.db.migrations.executor import MigrationExecutor
from django.test import Client, TestCase, TransactionTestCase

from .test_world import triangle
from .tests import ApiMixin, uid


class VenueTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.outside = self.api("POST", "spaces", {"name": "其他空间"})["token"]

    def listing(self, price=3, growth=4):
        listing = {"id": uid(), "title": "免打扫卫生卡", "description": "把今晚的扫地交给我",
                   "price": price, "growth": growth}
        self.api("POST", "venues/listings", listing, self.at)
        return listing

    def task(self, reward=3):
        task = {"id": uid(), "title": "给花浇水", "reward": reward}
        self.api("POST", "venues/tasks", task, self.at)
        return task

    def archive(self, token, req_id=None, recovery=None):
        if recovery:
            response = self.client.post("/api/export/personal-recovery", {"recovery": recovery},
                                        content_type="application/json")
        else:
            query = "?scope=shared&request_id=" + req_id if req_id else "?scope=personal"
            response = self.client.get("/api/export" + query, headers={"Authorization": "Bearer " + token})
        self.assertEqual(response.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(response.streaming_content))) as archive:
            return json.loads(archive.read("memowe.json")), {
                name: archive.read(name) for name in archive.namelist() if name.startswith("exhibits/")}

    def test_two_wallets_withdrawal_purchase_use_mutual_effect_and_retry(self):
        listing = self.listing()
        task = self.task()
        version = self.snapshot(self.at)["version"]
        route = f"venues/tasks/{task['id']}"
        self.api("POST", route + "/accept", {}, self.at, 403)
        self.api("POST", route + "/complete", {}, self.bt, 409)
        self.api("POST", route + "/accept", {}, self.outside, 404)
        self.api("POST", route + "/accept", {}, self.bt)
        self.api("DELETE", route, {}, self.at, 409)
        for _ in range(2):
            self.api("POST", route + "/complete", {}, self.bt)
        self.assertEqual(self.snapshot(self.bt)["wallet"]["coins"], 3)
        self.assertEqual(self.snapshot(self.at)["wallet"]["coins"], 0)
        self.assertEqual(self.snapshot(self.bt)["venues"]["tasks"][0]["status"], "done")
        self.assertNotEqual(self.snapshot(self.at)["version"], version)

        buy = f"venues/listings/{listing['id']}/buy"
        receipt = {"id": uid()}
        self.api("POST", buy, receipt, self.at, 403)
        self.api("POST", buy, receipt, self.outside, 404)
        self.api("POST", buy, receipt, self.bt)
        self.api("POST", buy, {"id": uid()}, self.bt, 409)
        self.api("DELETE", buy.rsplit("/", 1)[0], {}, self.bt, 403)
        self.api("DELETE", buy.rsplit("/", 1)[0], {}, self.at)
        self.api("POST", buy, receipt, self.bt)
        self.api("POST", buy, {"id": uid()}, self.bt, 404)
        self.assertEqual(self.snapshot(self.at)["wallet"]["coins"], 3)
        before = self.snapshot(self.bt)
        self.assertFalse(before["venues"]["listings"])
        self.assertEqual(before["wallet"]["coins"], 0)
        self.assertIsNone(before["venues"]["inventory"][0]["used_at"])

        use = f"venues/items/{receipt['id']}/use"
        self.api("POST", use, {}, self.at, 403)
        self.api("POST", use, {}, self.outside, 404)
        self.api("POST", use, {}, self.bt)
        self.api("POST", use, {}, self.bt)
        self.assertEqual(self.snapshot(self.bt)["wallet"]["growth"], 4)
        loss = {"id": uid(), "amount": 3, "reason": "约好聊天却迟到了"}
        for _ in range(2):
            self.api("POST", "venues/feelings", loss, self.at)
        self.assertEqual(self.snapshot(self.bt)["venues"]["feelings"][0]["amount"], -3)
        self.assertEqual(self.snapshot(self.bt)["wallet"]["growth"], 1)
        self.api("POST", "venues/feelings", {**loss, "amount": 1}, self.at, 409)
        self.api("POST", "venues/feelings", {**loss, "id": uid()}, self.bt, 409)
        self.api("POST", "venues/feelings", {"id": uid(), "amount": 1}, self.bt)
        self.assertEqual(self.snapshot(self.at)["wallet"]["growth"], 0)
        self.assertTrue(self.snapshot(self.at)["venues"]["inventory"][0]["used_at"])

    def test_catalog_permissions_retries_and_validation(self):
        listing = self.listing()
        version = self.snapshot(self.at)["version"]
        self.api("POST", "venues/listings", listing, self.at)
        self.assertEqual(self.snapshot(self.at)["version"], version)
        self.api("POST", "venues/listings", {**listing, "title": "改价"}, self.at, 409)
        self.api("POST", "venues/listings", listing, self.bt, 409)
        self.api("POST", "venues/listings", {**listing, "id": uid(), "price": 0}, self.at, 400)
        self.api("POST", "venues/listings", {**listing, "id": uid(), "growth": -1}, self.bt, 400)
        self.api("POST", "venues/tasks", {"id": uid(), "title": "坏金额", "reward": -5}, self.at, 400)
        task = self.task()
        route = f"venues/tasks/{task['id']}"
        self.api("DELETE", route, {}, self.bt, 403)
        self.api("DELETE", route, {}, self.at)
        self.api("POST", "venues/tasks", task, self.at)
        self.api("POST", route + "/accept", {}, self.bt, 404)
        self.assertFalse(self.snapshot(self.at)["venues"]["tasks"])

    def test_exhibit_immutable_retry_visibility_and_archives(self):
        data = {"title": "我的生日蛋糕", "description": "手工奶油草莓", "id": uid()}
        body = triangle()
        auth = {"Authorization": "Bearer " + self.at}
        def put(content):
            return self.client.post("/api/venues/exhibits", {**data,
                                    "file": SimpleUploadedFile("cake.glb", content)}, headers=auth)
        self.assertEqual(put(b"wrong").status_code, 400)
        self.assertFalse(self.snapshot(self.at)["venues"]["exhibits"])
        self.assertEqual(put(body).status_code, 200)
        self.assertEqual(put(body).status_code, 200)
        info = self.snapshot(self.bt)["venues"]["exhibits"][0]
        self.assertEqual(info["model"]["sha256"], hashlib.sha256(body).hexdigest())
        self.assertEqual(info["title"], data["title"])
        route = f"venues/exhibits/{data['id']}"
        result = self.client.get("/api/" + route + "/model", headers={"Authorization": "Bearer " + self.bt})
        self.assertEqual(b"".join(result.streaming_content), body)
        self.api("GET", route + "/model", token=self.outside, expected=404)
        self.api("DELETE", route, token=self.bt, expected=403)
        consent = self.api("POST", "export/requests", token=self.bt)["id"]
        self.api("POST", f"export/requests/{consent}/approve", token=self.at)
        shared, models = self.archive(self.bt, consent)
        self.assertEqual(models[shared["venues"]["exhibits"][0]["model"]["path"]], body)
        self.assertFalse(self.archive(self.bt)[1])
        self.assertEqual(len(self.archive(self.at)[1]), 1)
        text_only = {"id": uid(), "title": "初遇的夜晚"}
        self.api("POST", "venues/exhibits", text_only, self.bt)
        self.api("GET", f"venues/exhibits/{text_only['id']}/model", token=self.bt, expected=404)
        self.api("GET", "export?scope=shared&request_id="+consent, token=self.at, expected=403)
        self.api("DELETE", route, token=self.at)
        self.assertEqual(put(body).status_code, 200)
        self.api("GET", route + "/model", token=self.at, expected=404)
        self.assertFalse(self.archive(self.at)[1])
        data["id"] = uid()
        self.assertEqual(put(body).status_code, 200)
        self.api("POST", "disconnect", token=self.bt)
        self.api("GET", "venues/exhibits/" + data["id"] + "/model", token=self.at, expected=401)
        recovered, files = self.archive(None, recovery=self.a["recovery"])
        self.assertEqual(len(files), 1)
        self.assertEqual(recovered["venues"]["exhibits"][0]["id"], data["id"])
        self.assertEqual(self.archive(None, recovery=self.b["recovery"])[1], {})


class VenueConcurrencyTests(ApiMixin, TransactionTestCase):
    def test_two_purchases_compete_for_one_balance_and_one_task_pays_once(self):
        if connection.vendor == "sqlite" and "memory" in str(connection.settings_dict["NAME"]):
            self.skipTest("Run with MEMOWE_SQLITE_TEST_PATH for SQLite's file-backed write locks")
        self.pair()
        task = {"id": uid(), "title": "洗杯子", "reward": 5}
        self.api("POST", "venues/tasks", task, self.at)
        self.api("POST", f"venues/tasks/{task['id']}/accept", token=self.bt)
        def parallel(path, bodies):
            gate = Barrier(len(bodies))
            def send(body):
                gate.wait(timeout=5)
                try:
                    return Client().post("/api/"+path, body, content_type="application/json",
                                         headers={"Authorization": "Bearer " + self.bt}).status_code
                finally:
                    connections.close_all()
            with ThreadPoolExecutor(max_workers=len(bodies)) as pool:
                return sorted(pool.map(send, bodies))
        self.assertEqual(parallel(f"venues/tasks/{task['id']}/complete", [{}, {}]), [200, 200])
        listing = {"id": uid(), "title": "休息一晚", "price": 5, "growth": 2}
        self.api("POST", "venues/listings", listing, self.at)
        self.assertEqual(parallel(f"venues/listings/{listing['id']}/buy", [{"id": uid()}, {"id": uid()}]), [200, 409])
        self.assertEqual(self.snapshot(self.bt)["wallet"]["coins"], 0)
        snapshot = self.snapshot(self.at)
        self.assertEqual(snapshot["wallet"]["coins"], 5)
        self.assertEqual(len(snapshot["venues"]["inventory"]), 1)


class PreviousWalletMigrationTests(TransactionTestCase):
    def test_previous_redeemed_decoration_odd_coin_and_single_member(self):
        target = ("core", "0007_personal_wallets_and_venues")
        old = ("core", "0006_landmark_glb")
        executor = MigrationExecutor(connection)
        self.addCleanup(lambda: MigrationExecutor(connection).migrate(executor.loader.graph.leaf_nodes()))
        executor.migrate([old])
        try:
            apps = executor.loader.project_state([old]).apps
            spaces = apps.get_model("core", "Space")
            members = apps.get_model("core", "Member")
            days = apps.get_model("core", "EarnedDay")
            decorations = apps.get_model("core", "Redemption")
            pair, single = spaces.objects.create(), spaces.objects.create()
            for space, count in ((pair, 2), (single, 1)):
                for slot in range(1, count+1):
                    members.objects.create(space=space, slot=slot, name="测试", recovery_hash=uid(), token_hash=uid())
                for day in range(1, 7):
                    days.objects.create(space=space, date=f"2026-01-{day:02d}")
                decorations.objects.create(space=space, item="wood_frame", id=uid())
        finally:
            executor = MigrationExecutor(connection)
            executor.migrate([target])
        apps = executor.loader.project_state([target]).apps
        members = apps.get_model("core", "Member")
        self.assertEqual(list(members.objects.filter(space_id=pair.pk).order_by("slot").values_list("coins", flat=True)), [2, 1])
        self.assertEqual(members.objects.get(space_id=single.pk).coins, 3)
