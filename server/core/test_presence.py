import json

from asgiref.sync import async_to_sync
from asgiref.testing import ApplicationCommunicator
from channels.db import database_sync_to_async
from django.test import TransactionTestCase
from memowe.asgi import application

from .tests import ApiMixin


class DistrictPresenceTests(ApiMixin, TransactionTestCase):
    def setUp(self):
        self.pair()
        self.first_id = self.snapshot(self.at)["me"]["id"]
        self.second_id = self.snapshot(self.bt)["me"]["id"]
        self.other = self.api("POST", "spaces", {"name": "别的星球"})["token"]

    async def connect_district(self, token, accepted=True, path="/api/district/live", denied=4401):
        socket = ApplicationCommunicator(application, {
            "type": "websocket", "path": path,
            "headers": [(b"authorization", f"Bearer {token}".encode())],
        })
        await socket.send_input({"type": "websocket.connect"})
        response = await socket.receive_output()
        if accepted:
            self.assertEqual(response["type"], "websocket.accept")
            self.assertEqual(await self.message(socket), {"type": "joined"})
        else:
            self.assertEqual(response, {"type": "websocket.close", "code": denied})
        return socket

    @staticmethod
    async def message(socket):
        return json.loads((await socket.receive_output(timeout=2))["text"])

    @staticmethod
    async def pose(socket, **data):
        await socket.send_input({"type": "websocket.receive", "text": json.dumps({"type": "pose", **data})})

    @staticmethod
    async def leave(socket):
        await socket.send_input({"type": "websocket.disconnect", "code": 1000})
        await socket.wait()

    def test_join_bidirectional_game_coordinates_no_history_and_leave(self):
        version = self.snapshot(self.at)["version"]

        async def scenario():
            a = await self.connect_district(self.at)
            c = await self.connect_district(self.other)
            # A's avatar already stands in the square when B arrives.
            await self.pose(a, x=1.23456, z=-2.4378, yaw=0.5, latitude=31, longitude=121,
                            member_id="spoof", session="spoof", title="private text")
            self.assertTrue(await a.receive_nothing(timeout=0.12))
            b = await self.connect_district(self.bt)
            initial = await self.message(b)
            self.assertEqual(initial, {
                "type": "pose", "x": 1.235, "z": -2.438, "yaw": 0.5,
                "member_id": self.first_id, "session": initial["session"],
            })
            self.assertNotEqual(initial["session"], "spoof")
            await self.pose(b, x=3, z=4, yaw=-1)
            seen_by_a = await self.message(a)
            self.assertEqual(seen_by_a, {
                "type": "pose", "x": 3, "z": 4, "yaw": -1,
                "member_id": self.second_id, "session": seen_by_a["session"],
            })
            # Neither partner receives the unrelated room's update.
            await self.pose(c, x=100, z=101, yaw=0)
            self.assertTrue(await a.receive_nothing(timeout=0.12))
            self.assertTrue(await b.receive_nothing(timeout=0.12))
            self.assertTrue(await c.receive_nothing(timeout=0.12))
            await self.pose(a, x=2, z=3, yaw=0)
            self.assertEqual((await self.message(b))["x"], 2)
            await self.leave(a)
            self.assertEqual(await self.message(b), {
                "type": "left", "member_id": self.first_id, "session": initial["session"],
            })
            self.assertTrue(await c.receive_nothing(timeout=0.12))
            await self.leave(b)
            await self.leave(c)

        async_to_sync(scenario)()
        self.assertEqual(self.api("GET", f"state?since={version}", token=self.at)["unchanged"], True)
        # A new connection cannot recover a departed avatar's last pose.
        async def visit_again():
            b = await self.connect_district(self.bt)
            self.assertTrue(await b.receive_nothing(timeout=0.12))
            await self.leave(b)

        async_to_sync(visit_again)()

    def test_invalid_credentials_invalid_pose_and_revocation(self):
        async def scenario():
            bad = await self.connect_district("expired", accepted=False)
            await self.leave(bad)
            a = await self.connect_district(self.at)
            b = await self.connect_district(self.bt)
            for invalid in [{"x": True, "z": 0, "yaw": 0}, {"x": 0, "z": "1", "yaw": 0},
                            {"x": 999, "z": 0, "yaw": 0}, {"x": 0, "z": 0, "yaw": 11},
                            {"latitude": 31.234, "longitude": 121.567}]:
                await self.pose(a, **invalid)
            self.assertTrue(await b.receive_nothing(timeout=0.15))
            await database_sync_to_async(self.api)("POST", "recover", {"recovery": self.a["recovery"]})
            self.assertEqual((await a.receive_output())["code"], 4401)
            await self.leave(a)
            self.assertEqual((await self.message(b))["type"], "left")
            await self.leave(b)

        async_to_sync(scenario)()


    def test_landmark_rooms_only_share_live_poses_between_members_at_the_same_unlocked_place(self):
        def add_place(name, lon):
            return self.create_activity(places=[name], location_pins=[
                {"place": name, "latitude": 30, "longitude": lon, "kind": "park"}])

        first = add_place("长椅", 121)
        add_place("公园", 122)
        by_name = {loc["name"]: loc["id"] for loc in self.snapshot(self.at)["planet"]["locations"]}
        path = f'/api/planet/locations/{by_name["长椅"]}/live'
        park = f'/api/planet/locations/{by_name["公园"]}/live'

        async def scenario():
            foreign = await self.connect_district(self.other, accepted=False, path=path, denied=4404)
            await self.leave(foreign)
            a = await self.connect_district(self.at, path=path)
            square = await self.connect_district(self.bt)
            elsewhere = await self.connect_district(self.bt, path=park)
            await self.pose(a, x=1.25, y="upstairs", z=-2, yaw=0)
            await self.pose(a, x=1.25, y=3.7, z=-2, yaw=0.4, latitude=30, longitude=121)
            b = await self.connect_district(self.bt, path=path)
            seen = await self.message(b)
            self.assertEqual((seen["member_id"], seen["x"], seen["y"]), (self.first_id, 1.25, 3.7))
            self.assertNotIn("latitude", seen)
            self.assertTrue(await square.receive_nothing(timeout=0.12))
            self.assertTrue(await elsewhere.receive_nothing(timeout=0.12))
            await self.pose(b, x=3.5, z=2, yaw=0)
            self.assertEqual((await self.message(a))["x"], 3.5)
            await self.leave(b)
            self.assertEqual((await self.message(a))["type"], "left")
            # The source author withdraws the final memory. Existing and new visits both close.
            await database_sync_to_async(self.api)("DELETE", "activities/" + first, token=self.at)
            self.assertEqual((await a.receive_output())["code"], 4404)
            await self.leave(a)
            missing = await self.connect_district(self.bt, accepted=False, path=path, denied=4404)
            await self.leave(missing)
            await self.leave(square)
            await self.leave(elsewhere)
        async_to_sync(scenario)()
