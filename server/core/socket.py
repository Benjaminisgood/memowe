from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer

from .api import member_for_token, room_group


class ChatSocket(AsyncJsonWebsocketConsumer):
    @database_sync_to_async
    def active_member(self):
        return member_for_token(self.authorization)

    async def connect(self):
        headers = dict(self.scope.get("headers", []))
        self.authorization = headers.get(b"authorization", b"").decode("latin1")
        member = await self.active_member()
        if not member:
            await self.close(code=4401)
            return
        self.room = room_group(member.space_id)
        await self.channel_layer.group_add(self.room, self.channel_name)
        if not await self.active_member():
            await self.close(code=4401)
            return
        await self.accept()
        # Also covers writes between the initial HTTP state load and the subscription.
        await self.send_json({"type": "state_changed"})

    async def disconnect(self, close_code):
        if hasattr(self, "room"):
            await self.channel_layer.group_discard(self.room, self.channel_name)

    async def receive_json(self, content, **kwargs):
        if not await self.active_member():
            await self.close(code=4401)
            return
        await self.send_json({"type": "pong"})

    async def room_changed(self, event):
        if not await self.active_member():
            await self.close(code=4401)
            return
        await self.send_json({"type": "state_changed"})

    async def room_close(self, event):
        await self.close(code=4401)
