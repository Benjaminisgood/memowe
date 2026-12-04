from django.urls import path
from . import views

urlpatterns = [path(name, getattr(views, name)) for name in ("overview", "state", "preference", "change", "sound", "recognize")]
