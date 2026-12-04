import io
import json
from concurrent.futures import ThreadPoolExecutor
from datetime import date
from threading import Barrier
from unittest.mock import patch
from zipfile import ZipFile

from django.db import connection, connections
from django.test import Client, TestCase, TransactionTestCase

from .models import ActivityMilestone
from .tests import ApiMixin, uid


class MilestoneTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.item = self.create_activity(when="2022-03-06", title="搬进新家")
        self.path = f"activities/{self.item}/milestone"
        self.proposal = {"id": uid(), "action": "propose", "reason": "这是我们第一次住在一起。",
                         "source": {"title": "搬进新家", "date": "2022-03-06", "status": "done"}}
        self.key = self.proposal["id"]

    def decision(self, action, token, expected=200, **fields):
        return self.api("POST", self.path, {"id": self.key, "action": action, **fields}, token, expected)

    def stamp(self, token):
        return next(row["milestone"] for row in self.snapshot(token)["activities"] if row["id"] == self.item)

    def test_one_proposal_two_people_and_retries_do_not_award_points(self):
        before = self.snapshot(self.at)
        self.assertIsNone(self.stamp(self.bt))
        fields = self.proposal
        proposed = self.api("POST", self.path, fields, self.bt)["milestone"]
        version = self.snapshot(self.at)["version"]
        self.assertEqual(proposed, self.stamp(self.at))
        self.assertEqual(proposed["status"], "proposed")
        self.assertIsNone(proposed["confirmed_by_id"])
        self.assertEqual(self.api("POST", self.path, fields, self.bt)["milestone"], proposed)
        self.assertEqual(version, self.snapshot(self.at)["version"])
        self.decision("confirm", self.bt, 403)
        self.api("POST", self.path, {**fields, "id": uid()}, self.at, 409)
        self.api("POST", self.path, {**fields, "reason": "后来想出的另一件事。"}, self.bt, 409)
        awarded = self.decision("confirm", self.at)["milestone"]
        self.assertEqual(awarded, {**proposed, "status": "awarded", "confirmed_by_id": before["me"]["id"]})
        self.assertEqual(self.stamp(self.bt), awarded)
        confirmed = self.snapshot(self.at)
        self.decision("confirm", self.at)
        self.assertEqual(confirmed["version"], self.snapshot(self.at)["version"])
        self.assertEqual(confirmed["messages"], before["messages"])
        self.assertEqual(confirmed["wallet"], before["wallet"])
        self.decision("remove", self.bt, 409, expected_status="proposed")
        self.assertEqual(self.stamp(self.at), awarded)
        self.decision("remove", self.bt, expected_status="awarded")
        self.decision("remove", self.bt, expected_status="awarded")
        self.assertIsNone(self.stamp(self.at))
        self.decision("confirm", self.at, 409)
        self.api("POST", self.path, fields, self.bt, 409)

    def test_decline_retry_and_stale_confirmation_never_affect_new_proposal(self):
        self.api("POST", self.path, self.proposal, self.at)
        self.decision("remove", self.bt, expected_status="proposed")
        self.assertIsNone(self.stamp(self.at))
        self.assertEqual(ActivityMilestone.objects.get(id=self.key).reason, "")
        new = self.api("POST", self.path, {**self.proposal, "id": uid()}, self.bt)["milestone"]
        self.decision("confirm", self.at, 409)
        self.decision("remove", self.bt, 409, expected_status="proposed")
        self.decision("remove", self.at, expected_status="proposed", id=new["id"])
        self.assertIsNone(self.stamp(self.bt))

    def test_only_explicit_shared_dated_past_records_can_be_nominated(self):
        stranger = self.api("POST", "spaces", {"name": "无关账号"})
        self.api("POST", self.path, self.proposal, expected=401)
        self.api("POST", self.path, self.proposal, stranger["token"], 404)
        self.api("POST", self.path, {**self.proposal, "reason": "    "}, self.at, 400)
        self.api("POST", self.path, {**self.proposal, "reason": "值" * 201}, self.at, 400)
        self.api("POST", self.path, {"action": "propose", "id": uid(), "reason": "意义"}, self.at, 400)
        self.api("POST", self.path, {**self.proposal, "source": {**self.proposal["source"], "title": "旧称"}}, self.at, 409)
        with patch("core.milestones.today", return_value=date(2022, 3, 5)):
            self.api("POST", self.path, self.proposal, self.at, 409)
        secret = self.api("POST", "private-journals", {"id": uid(), "title": "秘密", "date": "2022-03-06"}, self.at)
        self.api("POST", f"activities/{secret['id']}/milestone", self.proposal, self.at, 404)
        for status, day in (("planned", "2022-03-06"), ("cancelled", "2022-03-06"), ("journal", None)):
            key = self.create_activity(when=day, status=status)
            self.api("POST", f"activities/{key}/milestone", self.proposal, self.at, 409)
        solo = self.api("POST", "activities", {"id": self.proposal["id"], **self.proposal["source"]}, stranger["token"])
        self.assertEqual(solo, {})
        self.api("POST", f"activities/{self.key}/milestone", self.proposal, stranger["token"], 409)
        self.assertFalse(ActivityMilestone.objects.exists())

    def test_changing_then_restoring_source_does_not_restore_consent(self):
        path = f"activities/{self.item}"
        for change in ({"title": "另一个家"}, {"date": "2022-03-07"}, {"status": "journal"}, {"status": "planned"}):
            key = uid()
            self.api("POST", self.path, {**self.proposal, "id": key}, self.at)
            self.decision("confirm", self.bt, id=key)
            self.api("PATCH", path, change, self.bt)
            self.api("PATCH", path, self.proposal["source"], self.at)
            self.assertIsNone(self.stamp(self.at))
            self.decision("confirm", self.bt, 409, id=key)
        self.api("POST", self.path, self.proposal, self.at)
        self.api("PATCH", path, {"body": "后来补写了一段。"}, self.bt)
        self.assertEqual(self.stamp(self.at)["reason"], self.proposal["reason"])
        self.api("DELETE", path, token=self.at)
        self.decision("confirm", self.bt, 404)
        self.assertFalse(ActivityMilestone.objects.filter(withdrawn=False).exists())

    def archive(self, token, suffix=""):
        res = self.client.get("/api/export" + suffix, headers={"Authorization": "Bearer " + token})
        self.assertEqual(res.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(res.streaming_content))) as archive:
            return json.loads(archive.read("memowe.json")), archive.read("回忆.txt").decode()

    def test_shared_journal_and_export(self):
        self.api("PATCH", f"activities/{self.item}", {"status": "journal"}, self.at)
        proposal = {**self.proposal, "source": {**self.proposal["source"], "status": "journal"}}
        self.api("POST", self.path, proposal, self.bt)
        self.decision("confirm", self.at)
        manifest, text = self.archive(self.at)
        self.assertIsNone(manifest["activities"][0]["milestone"])
        self.assertNotIn(proposal["reason"], text)
        export = self.api("POST", "export/requests", token=self.at)["id"]
        self.api("POST", f"export/requests/{export}/approve", token=self.bt)
        data, text = self.archive(self.bt, f"?scope=shared&request_id={export}")
        self.assertEqual(data["activities"][0]["milestone"], self.stamp(self.at))
        self.assertIn(proposal["reason"], text)


class MilestoneRaceTests(ApiMixin, TransactionTestCase):
    def test_concurrent_nominations_and_confirmation_retries_produce_one_award(self):
        if connection.vendor == "sqlite" and "memory" in str(connection.settings_dict["NAME"]):
            self.skipTest("Use a file-backed SQLite test database for concurrent writers")
        self.pair()
        key = self.create_activity(when="2020-10-12", title="第一次旅行")
        path = f"/api/activities/{key}/milestone"
        def race(actions):
            gate = Barrier(2)
            def send(args):
                token, body = args
                try:
                    gate.wait(timeout=5)
                    res = Client().post(path, body, content_type="application/json",
                                        headers={"Authorization": "Bearer " + token})
                    return res.status_code
                finally:
                    connections.close_all()
            with ThreadPoolExecutor(max_workers=2) as pool:
                return list(pool.map(send, actions))
        proposal = {"action": "propose", "reason": "相隔一年终于见面", "source": {
            "title": "第一次旅行", "status": "done", "date": "2020-10-12"}}
        ids = [uid(), uid()]
        results = race([(self.at, {**proposal, "id": ids[0]}), (self.bt, {**proposal, "id": ids[1]})])
        self.assertEqual(sorted(results), [200, 409])
        winner = results.index(200)
        confirmation = ([self.bt, self.at][winner], {"action": "confirm", "id": ids[winner]})
        self.assertEqual(race([confirmation, confirmation]), [200, 200])
        self.assertEqual(ActivityMilestone.objects.filter(withdrawn=False, confirmed_by__isnull=False).count(), 1)
