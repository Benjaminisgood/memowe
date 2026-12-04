"""Real activity stops, saved memories and the two residents' shared planet."""
from math import asin, cos, isqrt, radians, sin, sqrt

from django.db.models import Prefetch

from .models import ActivityLocation, MapLocation, NpcNote


def activity_links():
    links = ActivityLocation.objects.select_related("location__landmark_model", "location__miniature").defer(
        "location__landmark_model__content", "location__miniature__content", "location__miniature__preview")
    return Prefetch("location_links", queryset=links)


def unlocked_locations(space):
    """A saved place opens when at least one visible, dated memory still links to it."""
    return space.locations.filter(links__activity__withdrawn=False, links__activity__status="done",
                                  links__activity__actual_date__isnull=False).distinct()


def orphan_cleanup(space, ids):
    if ids:
        MapLocation.objects.filter(space=space, id__in=ids, links__isnull=True).delete()


def unlink_stops(activity, removed):
    ids = list(removed.values_list("location_id", flat=True))
    if ids:
        removed.delete()
        orphan_cleanup(activity.space, ids)


def _metres(lat, lon, other):
    latitude_difference = radians(other.latitude - lat)
    longitude_difference = radians(other.longitude - lon)
    haversine = (sin(latitude_difference / 2) ** 2 +
                 cos(radians(lat)) * cos(radians(other.latitude)) * sin(longitude_difference / 2) ** 2)
    return 12_742_000 * asin(sqrt(min(1.0, haversine)))


def anchor_for(member, label, lat, lon, kind):
    lat, lon = round(lat, 6), round(lon, 6)
    if abs(lat) == 90:
        lon = 0.0
    elif lon == 180:
        lon = -180.0
    locations = member.space.locations
    exact = locations.filter(latitude=lat, longitude=lon).first()
    if exact:
        return exact
    # Absorb ordinary GPS jitter at an already named stop, including across ±180°.
    neighbours = locations.filter(name__iexact=label, latitude__range=(lat - 0.00015, lat + 0.00015))
    nearest = min(((_metres(lat, lon, p), str(p.id), p) for p in neighbours), default=None)
    if nearest and nearest[0] <= 15:
        return nearest[2]
    return locations.create(author=member, name=label, latitude=lat, longitude=lon, kind=kind)


def link_anchor(member, activity, label, location):
    link = activity.location_links.filter(label=label).first()
    if link and link.location_id == location.id:
        return
    old_id = link.location_id if link else None
    ActivityLocation.objects.update_or_create(activity=activity, label=label, defaults={
        "location": location, "author": member,
    })
    return old_id


def anchor_data(location):
    return {"id": location.id, "name": location.name, "latitude": location.latitude,
            "longitude": location.longitude, "kind": location.kind}


def model_status(location, model, slot="model"):
    version = getattr(location, f"{slot}_version")
    data = None
    if model is not None:
        data = {"version": version, "name": model.name, "size": model.size,
                "sha256": model.sha256, "author_id": model.author_id}
        if slot == "miniature":
            data.update(preview_sha256=model.preview_sha256 or None, preview_size=model.preview_size or None)
    return {f"{slot}_version": version, slot: data}


def planet_data(activities):
    locations = {}
    for activity in activities:
        if activity.status == "cancelled":
            continue
        # Several display names in one outing can refer to a single venue.
        for anchor in {link.location_id: link.location for link in activity.location_links.all()}.values():
            if anchor.id not in locations:
                locations[anchor.id] = {**anchor_data(anchor), **model_status(anchor, getattr(anchor, "landmark_model", None)),
                                        **model_status(anchor, getattr(anchor, "miniature", None), "miniature"),
                                        "activity_ids": [], "memory_activity_ids": [], "first_memory_date": None}
            data = locations[anchor.id]
            data["activity_ids"].append(activity.id)
            if activity.status == "done" and activity.actual_date:
                data["memory_activity_ids"].append(activity.id)
                data["first_memory_date"] = min(data["first_memory_date"] or activity.actual_date, activity.actual_date)
    for data in locations.values():
        data["unlocked"] = bool(data["memory_activity_ids"])
    rows = sorted(locations.values(), key=lambda row: (not row["unlocked"], row["name"], str(row["id"])))
    count = sum(row["unlocked"] for row in rows)
    completed = (isqrt(1 + 8 * count) - 1) // 2
    return {"locations": rows, "unlocked_count": count, "level": completed + 1,
            "current_threshold": completed * (completed + 1) // 2,
            "next_threshold": (completed + 1) * (completed + 2) // 2}


def note_data(notes):
    return list(notes.order_by("npc_id", "author__slot").values(
        "npc_id", "npc_name", "author_id", "text", "updated_at"))


def current_npc_name(space, npc_id):
    for people in space.activities.filter(withdrawn=False).values_list("people", flat=True):
        for person in people:
            if person["id"] == str(npc_id):
                return person["name"]
    return None


def detach_npc_notes(space, absent):
    NpcNote.objects.filter(space=space, npc_id__in=absent).update(visible=False)
