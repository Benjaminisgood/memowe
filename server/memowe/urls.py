from core import landmark_assets
from django.conf import settings
from django.http import JsonResponse
from django.urls import include, path
from core import agent_identity, agent_turns
from core import memory_search, npc_media
from core import stickers
from core import memory_cards
from core import private_journals
from core import reactions
from core import milestones

from core import api, exports, push, venues, pairroom, voice_notes


def health(request):
    return JsonResponse({"status": "ok"})


urlpatterns = [
    path("health", health),
    path("api/health", health),
    path("api/spaces", api.spaces),
    path("api/join", api.join),
    path("api/recover", api.recover),
    path("api/devices", push.devices),
    path("api/devices/revoke", push.revoke_device),
    path("api/export", exports.download_export),
    path("api/export/personal-recovery", exports.personal_recovery),
    path("api/export/requests", exports.export_request),
    path("api/export/requests/<uuid:request_id>/approve", exports.approve),
    path("api/state", api.state),
    path("api/messages", api.messages),
    path("api/chat/npc-media/<uuid:key>", npc_media.download),
    path("api/chat/agent/preview", agent_turns.retired),
    path("api/chat/agent/apply", agent_turns.retired),
    path("api/chat/agent/name", agent_identity.name_setting),
    path("api/chat/agent/cards/<uuid:key>/review", agent_turns.review),
    path("api/chat/agent/cards/<uuid:key>/retry", agent_turns.retry),
    path("api/chat/memories/search", memory_search.search),
    path("api/chat/memories/answer", memory_search.answer),
    path("api/stickers", stickers.create),
    path("api/chat/memory-cards", memory_cards.create),
    path("api/chat/memory-cards/<uuid:key>/answer", memory_cards.answer),
    path("api/chat/memory-cards/<uuid:key>/title", memory_cards.suggest_title),
    path("api/chat/memory-cards/<uuid:key>/collect", memory_cards.collect),
    path("api/messages/<uuid:message_id>/reaction", reactions.reaction),
    path("api/messages/<uuid:message_id>", api.message_detail),
    path("api/anniversaries", api.anniversaries),
    path("api/anniversaries/<uuid:anniversary_id>", api.anniversary_detail),
    path("api/activities", api.activities),
    path("api/private-journals", private_journals.collection),
    path("api/private-journals/<uuid:key>", private_journals.detail),
    path("api/activities/<uuid:activity_id>", api.activity_detail),
    path("api/activities/<uuid:activity_id>/milestone", milestones.decide),
    path("api/activities/<uuid:activity_id>/contributions", api.contributions),
    path("api/activities/<uuid:activity_id>/contributions/<uuid:contribution_id>", api.contribution_detail),
    path("api/activities/<uuid:activity_id>/visits", api.visits),
    path("api/activities/<uuid:activity_id>/location", api.activity_location),
    path("api/planet/locations/<uuid:location_id>/model", landmark_assets.model),
    path("api/planet/locations/<uuid:location_id>/miniature", landmark_assets.miniature),
    path("api/planet/locations/<uuid:location_id>/miniature/preview", landmark_assets.miniature_preview),
    path("api/planet/locations/<uuid:location_id>/notes", voice_notes.notes),
    path("api/planet/locations/<uuid:location_id>/notes/<uuid:key>/media", voice_notes.media),
    path("api/planet/locations/<uuid:location_id>/notes/<uuid:key>", voice_notes.remove),
    path("api/planet/locations/<uuid:location_id>/voice-notes", voice_notes.notes, {"legacy": True}),
    path("api/planet/locations/<uuid:location_id>/voice-notes/<uuid:key>/audio", voice_notes.media, {"audio_only": True}),
    path("api/planet/locations/<uuid:location_id>/voice-notes/<uuid:key>", voice_notes.remove),
    path("api/npcs/<uuid:npc_id>/note", api.npc_note),
    path("api/pairroom/<slug:card_id>/<slug:action>", pairroom.interact),
    path("api/venues/listings", venues.listings),
    path("api/venues/listings/<uuid:key>", venues.listing_detail),
    path("api/venues/listings/<uuid:key>/buy", venues.buy),
    path("api/venues/items/<uuid:key>/use", venues.use),
    path("api/venues/tasks", venues.tasks),
    path("api/venues/tasks/<uuid:key>", venues.task_detail),
    path("api/venues/tasks/<uuid:key>/accept", venues.accept_task),
    path("api/venues/tasks/<uuid:key>/complete", venues.complete_task),
    path("api/venues/feelings", venues.feelings),
    path("api/venues/exhibits", venues.exhibits),
    path("api/venues/exhibits/<uuid:key>", venues.exhibit_detail),
    path("api/venues/exhibits/<uuid:key>/model", venues.exhibit_model),
    path("api/wallet/redeem", api.redeem),
    path("api/disconnect", api.disconnect),
    path("api/assets", api.upload),
    path("api/assets/<uuid:asset_id>", api.download),
]

if "child_visit" in settings.INSTALLED_APPS:
    urlpatterns.append(path("api/plugins/child-visit/", include("child_visit.urls")))

if "chat_play" in settings.INSTALLED_APPS:
    urlpatterns.append(path("api/plugins/chat-play/", include("chat_play.urls")))
