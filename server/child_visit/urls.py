from django.urls import path

from . import views

urlpatterns = [
    path("state", views.state),
    path("presence", views.state, {"include_messages": False}),
    path("preferences", views.preferences),
    path("invite", views.invite),
    path("decision", views.decision),
    path("message", views.message),
    path("end", views.end),
]
