"""Live, authenticated game positions. Real-world coordinates never enter this socket."""
import math
import time
from uuid import uuid4

from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer

from .api import member_for_token, room_group
from .world import unlocked_locations


class DistrictSocket(AsyncJsonWebsocketConsumer):
    @database_sync_to_async
    def member(self):
        return member_for_token(self.authorization)

    @database_sync_to_async
    def place_is_open(self, member):
        return unlocked_locations(member.space).filter(pk=self.location_id).exists()

    async def connect(self):
        self.authorization = dict(self.scope.get("headers", [])).get(b"authorization", b"").decode("latin1")
        member = await self.member()
        if member is None:
            await self.close(code=4401)
            return
        self.location_id = self.scope["url_route"]["kwargs"].get("location_id")
        if self.location_id and not await self.place_is_open(member):
            await self.close(code=4404)
            return
        self.member_id = str(member.id)
        self.room = room_group(member.space_id)
        self.district = f"district.{member.space_id}"
        if self.location_id:
            self.district += f".{self.location_id}"
        self.session = uuid4().hex
        self.pose = None
        self.last_send = self.last_check = 0.0
        await self.channel_layer.group_add(self.room, self.channel_name)
        await self.channel_layer.group_add(self.district, self.channel_name)
        await self.accept()
        await self.send_json({"type": "joined"})
        await self.channel_layer.group_send(self.district, {"type": "district.probe", "source": self.channel_name})

    async def authorized(self):
        now = time.monotonic()
        if now - self.last_check >= 2:
            member = await self.member()
            if member is None:
                await self.close(code=4401)
                return False
            if self.location_id and not await self.place_is_open(member):
                await self.close(code=4404)
                return False
            self.last_check = now
        return True

    async def receive_json(self, content, **kwargs):
        if not isinstance(content, dict) or content.get("type") != "pose" or not await self.authorized():
            return
        now = time.monotonic()
        if now - self.last_send < .09:
            return
        pose = {}
        extent = 1_000_000 if self.location_id else 500
        limits = [("x", extent), ("z", extent), ("yaw", 10)]
        if self.location_id and "y" in content:
            limits.append(("y", extent))
        for name, limit in limits:
            value = content.get(name)
            if type(value) not in (int, float) or not -limit <= value <= limit or not math.isfinite(value):
                return
            pose[name] = round(value, 3)
        self.last_send = now
        self.pose = {"type": "pose", "member_id": self.member_id, "session": self.session, **pose}
        await self.channel_layer.group_send(self.district, {"type": "district.forward", "data": self.pose})

    async def district_probe(self, event):
        if self.pose and self.channel_name != event["source"] and time.monotonic() - self.last_send < 15 and await self.authorized():
            await self.channel_layer.send(event["source"], {"type": "district.forward", "data": self.pose})

    async def district_forward(self, event):
        if event["data"]["member_id"] != self.member_id and await self.authorized():
            await self.send_json(event["data"])

    async def room_changed(self, event):
        # Credential rotation also emits a room notification.
        self.last_check = 0
        await self.authorized()

    async def room_close(self, event):
        await self.close(code=4401)

    async def disconnect(self, close_code):
        if hasattr(self, "district"):
            await self.channel_layer.group_discard(self.district, self.channel_name)
            await self.channel_layer.group_discard(self.room, self.channel_name)
            await self.channel_layer.group_send(self.district, {
                "type": "district.forward", "data": {"type": "left", "member_id": self.member_id, "session": self.session},
            })
