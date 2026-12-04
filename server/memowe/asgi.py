import os

from channels.routing import ProtocolTypeRouter, URLRouter
from django.core.asgi import get_asgi_application
from django.urls import path

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "memowe.settings")
http = get_asgi_application()

from core.socket import ChatSocket
from core.presence import DistrictSocket

application = ProtocolTypeRouter({
    "http": http,
    "websocket": URLRouter([
        path("api/ws", ChatSocket.as_asgi()),
        path("api/district/live", DistrictSocket.as_asgi()),
        path("api/planet/locations/<uuid:location_id>/live", DistrictSocket.as_asgi()),
    ]),
})
