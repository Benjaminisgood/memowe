"""Only the author may address these entries. Their labels never create shared world objects."""
from rest_framework import serializers

from .api import Identified, Problem, endpoint, parsed
from .models import PrivateJournal


class PrivatePerson(serializers.Serializer):
    name = serializers.CharField(max_length=80)


class JournalInput(Identified):
    title = serializers.CharField(max_length=180)
    body = serializers.CharField(max_length=40000, required=False, allow_blank=True, trim_whitespace=False, default="")
    date = serializers.DateField(allow_null=True, required=False, default=None)
    places = serializers.ListField(child=serializers.CharField(max_length=160), max_length=32, required=False, default=list)
    people = PrivatePerson(many=True, max_length=50, required=False, default=list)
    visibility = serializers.ChoiceField(choices=["private"], required=False)
    revision = serializers.IntegerField(min_value=1, required=False)

    def validate_places(self, value):
        return list(dict.fromkeys(value))

    def validate_people(self, value):
        if any(not person.get("name") for person in value):
            raise serializers.ValidationError("请填写人物姓名")
        return [{"name": name} for name in dict.fromkeys(person["name"] for person in value)]


def entry_data(entry):
    return {"id": entry.key, "author_id": entry.author_id, "title": entry.title, "body": entry.body,
            "date": entry.date, "places": entry.places, "people": entry.people, "revision": entry.revision,
            "created_at": entry.created_at, "visibility": "private", "status": "journal"}


def owned_entries(member):
    return [entry_data(row) for row in member.private_journals.filter(withdrawn=False).order_by("-date", "-created_at")]


@endpoint("GET POST", broadcast=False)
def collection(request, member):
    if request.method == "GET":
        return {"entries": owned_entries(member)}
    data = parsed(JournalInput, request)
    key = data.pop("id")
    data.pop("revision", None)
    data.pop("visibility", None)
    entry, created = PrivateJournal.objects.get_or_create(author=member, key=key, defaults=data)
    if not created and (entry.withdrawn or any(getattr(entry, field) != value for field, value in data.items())):
        raise Problem("这篇手记已被修改或删除，请刷新后重试", 409)
    return entry_data(entry)


@endpoint("GET PATCH DELETE", broadcast=False)
def detail(request, member, key):
    entry = member.private_journals.filter(key=key).first()
    if not entry or (entry.withdrawn and request.method != "DELETE"):
        raise Problem("手记不存在", 404)
    if request.method == "GET":
        return entry_data(entry)
    if request.method == "DELETE":
        if not entry.withdrawn:
            # Retain only an idempotency tombstone so a delayed creation cannot restore a deleted secret.
            entry.title = entry.body = ""
            entry.date = None
            entry.places, entry.people = [], []
            entry.withdrawn = True
            entry.revision += 1
            entry.save(update_fields=["title", "body", "date", "places", "people", "withdrawn", "revision"])
        return {}
    data = parsed(JournalInput, request, partial=True)
    if data.pop("id", key) != key:
        raise Problem("不能更改手记编号")
    data.pop("visibility", None)
    expected = data.pop("revision", None)
    changes = {field: value for field, value in data.items() if getattr(entry, field) != value}
    if changes:
        if expected is not None and expected != entry.revision:
            raise Problem("手记已在其他设备修改，请刷新后重试", 409)
        for field, value in changes.items():
            setattr(entry, field, value)
        entry.revision += 1
        entry.save(update_fields=[*changes, "revision"])
    return entry_data(entry)
