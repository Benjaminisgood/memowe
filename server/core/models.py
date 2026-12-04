import uuid

from django.db import models


class Space(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    invite = models.CharField(max_length=32, unique=True, null=True)
    active = models.BooleanField(default=True)
    agent_name = models.CharField(max_length=24, default="AI")
    content_version = models.PositiveBigIntegerField(default=0)


class Member(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    space = models.ForeignKey(Space, related_name="members", on_delete=models.CASCADE)
    slot = models.PositiveSmallIntegerField()
    name = models.CharField(max_length=50)
    coins = models.PositiveBigIntegerField(default=0)
    recovery_hash = models.CharField(max_length=64, unique=True)
    token_hash = models.CharField(max_length=64, unique=True)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["space", "slot"], name="unique_seat"),
                       models.CheckConstraint(condition=models.Q(slot__in=[1, 2]), name="valid_seat")]


class Activity(models.Model):
    id = models.UUIDField(primary_key=True)
    space = models.ForeignKey(Space, related_name="activities", on_delete=models.CASCADE)
    author = models.ForeignKey(Member, on_delete=models.PROTECT)
    title = models.CharField(max_length=180)
    body = models.TextField(blank=True, default="")
    status = models.CharField(max_length=10)
    date = models.DateField(null=True)
    planned_date = models.DateField(null=True)
    time_note = models.CharField(max_length=40, blank=True, default="")
    actual_date = models.DateField(null=True)
    places = models.JSONField(default=list)
    people = models.JSONField(default=list)
    source = models.ForeignKey("Message", to_field="id", null=True, on_delete=models.SET_NULL, related_name="collections")
    parent = models.ForeignKey("self", null=True, on_delete=models.SET_NULL)
    withdrawn = models.BooleanField(default=False)
    reward_considered = models.BooleanField(default=False)
    co_created = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)


class ActivityMilestone(models.Model):
    id = models.UUIDField(primary_key=True)
    activity = models.ForeignKey(Activity, related_name="milestones", on_delete=models.CASCADE)
    proposer = models.ForeignKey(Member, related_name="+", on_delete=models.PROTECT)
    confirmed_by = models.ForeignKey(Member, related_name="+", null=True, on_delete=models.PROTECT)
    reason = models.CharField(max_length=200)
    title = models.CharField(max_length=180)
    date = models.DateField()
    source_status = models.CharField(max_length=10)
    withdrawn = models.BooleanField(default=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["activity"], condition=models.Q(withdrawn=False),
                                    name="one_live_milestone_per_record"),
            models.CheckConstraint(condition=~models.Q(proposer=models.F("confirmed_by")),
                                   name="other_member_confirms_milestone"),
        ]


class PrivateJournal(models.Model):
    author = models.ForeignKey(Member, on_delete=models.CASCADE, related_name="private_journals")
    key = models.UUIDField()
    title = models.CharField(max_length=180)
    body = models.TextField(blank=True, default="")
    date = models.DateField(null=True)
    places = models.JSONField(default=list)
    people = models.JSONField(default=list)
    revision = models.PositiveBigIntegerField(default=1)
    withdrawn = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["author", "key"], name="private_journal_author_key")]


class Message(models.Model):
    id = models.UUIDField(unique=True)
    seq = models.BigAutoField(primary_key=True)
    reply = models.ForeignKey("self", to_field="id", null=True, on_delete=models.SET_NULL)
    space = models.ForeignKey(Space, related_name="messages", on_delete=models.CASCADE)
    # A server-authored assistant reply has no human author.
    author = models.ForeignKey(Member, null=True, on_delete=models.PROTECT)
    text = models.TextField(blank=True)
    edit_version = models.PositiveIntegerField(default=0)
    edited_at = models.DateTimeField(null=True)
    is_edit_notice = models.BooleanField(default=False)
    asset_id = models.UUIDField(null=True)
    sticker_id = models.CharField(max_length=36, blank=True, default="")
    exhibit = models.ForeignKey("MuseumExhibit", null=True, on_delete=models.SET_NULL)
    memory_source_key = models.CharField(max_length=64, blank=True, default="")
    # Keep the card identifiable when a private landmark is later removed.
    place_invite_id = models.UUIDField(null=True)
    activity = models.ForeignKey(Activity, null=True, on_delete=models.SET_NULL)
    withdrawn = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)


class NpcChatAttachment(models.Model):
    message = models.OneToOneField(Message, to_field="id", primary_key=True,
                                   related_name="npc_attachment", on_delete=models.CASCADE)
    kind = models.CharField(max_length=8)
    name = models.CharField(max_length=160)
    photo = models.ForeignKey("artmedia.Asset", null=True, on_delete=models.CASCADE)
    content = models.BinaryField(null=True)
    digest = models.CharField(max_length=64, blank=True)


class AgentTurn(models.Model):
    prompt = models.OneToOneField(Message, to_field="id", on_delete=models.CASCADE, related_name="agent_request")
    reply = models.OneToOneField(Message, to_field="id", on_delete=models.CASCADE, related_name="agent_response",
                                 primary_key=True)
    sources = models.ManyToManyField(Message, related_name="dependent_agent_turns")
    status = models.CharField(max_length=12, default="queued", db_index=True)
    utc_offset_minutes = models.SmallIntegerField(default=0)
    lease = models.UUIDField(null=True)
    lease_until = models.DateTimeField(null=True)
    plan = models.JSONField(default=dict)
    approved_by = models.JSONField(default=list)
    declined_by = models.ForeignKey(Member, null=True, on_delete=models.PROTECT)
    result_id = models.UUIDField(null=True)


class AgentEvidence(models.Model):
    turn = models.ForeignKey(AgentTurn, related_name="evidence", on_delete=models.CASCADE)
    key = models.CharField(max_length=96, db_index=True)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["turn", "key"], name="unique_turn_evidence")]


class ChatSticker(models.Model):
    id = models.UUIDField(primary_key=True)
    space = models.ForeignKey(Space, related_name="stickers", on_delete=models.CASCADE)
    author = models.ForeignKey(Member, on_delete=models.PROTECT)
    caption = models.CharField(max_length=36)
    style = models.CharField(max_length=12)
    asset = models.ForeignKey("artmedia.Asset", null=True, on_delete=models.SET_NULL)
    created_at = models.DateTimeField(auto_now_add=True)


class MessageReaction(models.Model):
    message = models.ForeignKey(Message, to_field="id", related_name="reactions", on_delete=models.CASCADE)
    author = models.ForeignKey(Member, on_delete=models.CASCADE)
    sticker_id = models.CharField(max_length=36)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["message", "author"], name="one_reaction_per_message_member")]


class Contribution(models.Model):
    id = models.UUIDField(primary_key=True)
    activity = models.ForeignKey(Activity, related_name="contributions", on_delete=models.CASCADE)
    memory_card = models.ForeignKey("ChatMemoryCard", null=True, related_name="journal_lines", on_delete=models.SET_NULL)
    author = models.ForeignKey(Member, on_delete=models.PROTECT)
    text = models.TextField(blank=True)
    asset_id = models.UUIDField(null=True)
    withdrawn = models.BooleanField(default=False)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["memory_card", "author"], name="one_collected_line_per_member")]


class Visit(models.Model):
    activity = models.ForeignKey(Activity, related_name="visits", on_delete=models.CASCADE)
    member = models.ForeignKey(Member, on_delete=models.PROTECT)
    place = models.CharField(max_length=160)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["activity", "member", "place"], name="one_visit_per_stop")]


class MapLocation(models.Model):
    class Kind(models.TextChoices):
        HOME = "home"
        DINING = "dining"
        PARK = "park"
        CINEMA = "cinema"
        STATION = "station"
        LANDMARK = "landmark"
        OTHER = "other"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    space = models.ForeignKey(Space, related_name="locations", on_delete=models.CASCADE)
    author = models.ForeignKey(Member, on_delete=models.PROTECT)
    name = models.CharField(max_length=160)
    model_version = models.PositiveIntegerField(default=0)
    miniature_version = models.PositiveIntegerField(default=0)
    latitude = models.FloatField()
    longitude = models.FloatField()
    kind = models.CharField(max_length=16, choices=Kind, default=Kind.OTHER)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["space", "latitude", "longitude"], name="one_anchor_per_coordinate"),
            models.CheckConstraint(condition=models.Q(latitude__gte=-90, latitude__lte=90,
                                                      longitude__gte=-180, longitude__lt=180), name="valid_earth_anchor"),
        ]


class PlaceVoiceNote(models.Model):
    id = models.UUIDField(primary_key=True)
    location = models.ForeignKey(MapLocation, related_name="voice_notes", on_delete=models.CASCADE)
    author = models.ForeignKey(Member, on_delete=models.PROTECT)
    reply_to = models.ForeignKey("self", null=True, on_delete=models.SET_NULL)
    anchor_x = models.FloatField()
    anchor_y = models.FloatField()
    anchor_z = models.FloatField()
    model_version = models.PositiveIntegerField()
    sha256 = models.CharField(max_length=64, blank=True)
    kind = models.CharField(max_length=5, default="audio")
    text = models.TextField(blank=True, default="")
    mime_type = models.CharField(max_length=32, default="audio/mp4")
    content = models.BinaryField()
    withdrawn = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)


class ActivityLocation(models.Model):
    activity = models.ForeignKey(Activity, related_name="location_links", on_delete=models.CASCADE)
    label = models.CharField(max_length=160)
    location = models.ForeignKey(MapLocation, related_name="links", on_delete=models.CASCADE)
    author = models.ForeignKey(Member, on_delete=models.PROTECT)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["activity", "label"], name="one_location_per_activity_stop")]


class NpcEntity(models.Model):
    class Kind(models.TextChoices):
        PERSON = "person"
        OBJECT = "object"

    id = models.UUIDField(primary_key=True, editable=False)
    space = models.ForeignKey(Space, related_name="npc_entities", on_delete=models.CASCADE)
    kind = models.CharField(max_length=8, choices=Kind)
    name = models.CharField(max_length=80)
    bio = models.TextField(blank=True, default="")
    # Activity-only entries disappear when their last source is withdrawn.
    managed = models.BooleanField(default=False)
    media = models.ManyToManyField("NpcChatAttachment", related_name="npc_entities")

    class Meta:
        constraints = [models.UniqueConstraint(fields=["space", "kind", "name"], name="npc_kind_name_per_space")]


class NpcRelation(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    space = models.ForeignKey(Space, related_name="npc_relations", on_delete=models.CASCADE)
    source_entity = models.ForeignKey(NpcEntity, null=True, related_name="outgoing", on_delete=models.CASCADE)
    target_entity = models.ForeignKey(NpcEntity, null=True, related_name="incoming", on_delete=models.CASCADE)
    source_member = models.ForeignKey(Member, null=True, related_name="outgoing_npc_relations", on_delete=models.CASCADE)
    target_member = models.ForeignKey(Member, null=True, related_name="incoming_npc_relations", on_delete=models.CASCADE)
    label = models.CharField(max_length=80)

    class Meta:
        constraints = [
            models.CheckConstraint(condition=models.Q(source_entity__isnull=False, source_member__isnull=True)
                                   | models.Q(source_entity__isnull=True, source_member__isnull=False),
                                   name="one_npc_relation_source"),
            models.CheckConstraint(condition=models.Q(target_entity__isnull=False, target_member__isnull=True)
                                   | models.Q(target_entity__isnull=True, target_member__isnull=False),
                                   name="one_npc_relation_target"),
            *[models.UniqueConstraint(fields=[source, target, "label"], name=f"npc_edge_{source}_{target}")
              for source in ("source_entity", "source_member") for target in ("target_entity", "target_member")],
        ]


class NpcNote(models.Model):
    space = models.ForeignKey(Space, related_name="npc_notes", on_delete=models.CASCADE)
    npc_id = models.UUIDField()
    npc_name = models.CharField(max_length=80)
    visible = models.BooleanField(default=True)
    author = models.ForeignKey(Member, related_name="npc_notes", on_delete=models.CASCADE)
    text = models.CharField(max_length=1200)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["space", "npc_id", "author"], name="one_personal_npc_note")]



class EarnedDay(models.Model):
    space = models.ForeignKey(Space, related_name="earned_days", on_delete=models.CASCADE)
    date = models.DateField()

    class Meta:
        constraints = [models.UniqueConstraint(fields=["space", "date"], name="earn_once_per_day")]


class Redemption(models.Model):
    id = models.UUIDField(primary_key=True)
    space = models.ForeignKey(Space, related_name="redemptions", on_delete=models.CASCADE)
    item = models.CharField(max_length=32)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["space", "item"], name="own_each_decoration_once")]


class Device(models.Model):
    member = models.ForeignKey(Member, related_name="devices", on_delete=models.CASCADE)
    platform = models.CharField(max_length=12)
    provider = models.CharField(max_length=12)
    token = models.TextField()
    token_hash = models.CharField(max_length=64)
    revoke_hash = models.CharField(max_length=64, blank=True, default="")

    class Meta:
        constraints = [models.UniqueConstraint(fields=["provider", "token_hash"], name="one_device_per_provider")]


class PushJob(models.Model):
    device = models.ForeignKey(Device, related_name="jobs", on_delete=models.CASCADE)
    message = models.ForeignKey(Message, on_delete=models.CASCADE)
    attempts = models.PositiveSmallIntegerField(default=0)
    status = models.CharField(max_length=16, default="waiting")
    available_at = models.DateTimeField(db_index=True)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["device", "message"], name="one_message_notification")]


class ExportRequest(models.Model):
    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    space = models.ForeignKey(Space, on_delete=models.CASCADE, related_name="export_requests")
    requester = models.ForeignKey(Member, on_delete=models.CASCADE, related_name="+")
    approver = models.ForeignKey(Member, null=True, on_delete=models.CASCADE, related_name="+")
    created_at = models.DateTimeField(auto_now_add=True)
    expires_at = models.DateTimeField()
    approved_version = models.PositiveBigIntegerField(null=True)
    art_ids = models.JSONField(default=list)


class Anniversary(models.Model):
    id = models.UUIDField(primary_key=True)
    space = models.ForeignKey(Space, related_name="anniversaries", on_delete=models.CASCADE)
    author = models.ForeignKey(Member, on_delete=models.PROTECT)
    title = models.CharField(max_length=180)
    date = models.DateField()
    annual = models.BooleanField()
    withdrawn = models.BooleanField(default=False)


class LandmarkAsset(models.Model):
    author = models.ForeignKey(Member, on_delete=models.PROTECT)
    name = models.CharField(max_length=180)
    sha256 = models.CharField(max_length=64)
    size = models.PositiveIntegerField()
    content = models.BinaryField()

    class Meta:
        abstract = True


class LandmarkModel(LandmarkAsset):
    location = models.OneToOneField(MapLocation, related_name="landmark_model", on_delete=models.CASCADE)


class LandmarkMiniature(LandmarkAsset):
    location = models.OneToOneField(MapLocation, related_name="miniature", on_delete=models.CASCADE)
    preview = models.BinaryField(null=True)
    preview_sha256 = models.CharField(max_length=64, blank=True)
    preview_size = models.PositiveIntegerField(default=0)


class VenueRecord(models.Model):
    id = models.UUIDField(primary_key=True)
    space = models.ForeignKey(Space, on_delete=models.CASCADE)
    author = models.ForeignKey(Member, on_delete=models.PROTECT)
    title = models.CharField(max_length=100)
    description = models.CharField(max_length=1200, blank=True)
    withdrawn = models.BooleanField(default=False)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        abstract = True
        ordering = ("-created_at", "id")


class ShopListing(VenueRecord):
    price = models.PositiveIntegerField()
    growth = models.PositiveIntegerField(default=0)


class PurchasedItem(models.Model):
    # The immutable listing remains after it is taken off the shelf.
    id = models.UUIDField(primary_key=True)
    listing = models.ForeignKey(ShopListing, on_delete=models.PROTECT)
    owner = models.ForeignKey(Member, on_delete=models.PROTECT)
    purchased_at = models.DateTimeField(auto_now_add=True)
    used_at = models.DateTimeField(null=True)


class CoupleTask(VenueRecord):
    reward = models.PositiveIntegerField()
    assignee = models.ForeignKey(Member, on_delete=models.PROTECT, null=True, related_name="+")
    completed_at = models.DateTimeField(null=True)


class FeelingChange(models.Model):
    id = models.UUIDField(primary_key=True)
    space = models.ForeignKey(Space, on_delete=models.CASCADE)
    author = models.ForeignKey(Member, on_delete=models.PROTECT)
    amount = models.PositiveIntegerField()
    reason = models.CharField(max_length=500, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)


class MuseumExhibit(VenueRecord):
    # One atomic publish. Snapshots never select the binary payload.
    file_name = models.CharField(max_length=180, blank=True)
    size = models.PositiveIntegerField(default=0)
    sha256 = models.CharField(max_length=64, blank=True)
    content = models.BinaryField(null=True)
    # The editable geometry is separate from the immutable imported mesh.
    parts = models.JSONField(null=True)
    base_content = models.BinaryField(null=True)


class TeaParticipation(models.Model):
    member = models.ForeignKey(Member, on_delete=models.CASCADE, related_name="tea_participations")
    day = models.DateField()
    kind = models.CharField(max_length=16)
    joined = models.BooleanField(default=False)
    answer = models.CharField(max_length=600, blank=True)
    guess = models.CharField(max_length=100, blank=True)
    reply = models.CharField(max_length=600, blank=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=("member", "day", "kind"), name="unique_tea_response")
        ]


class ChatMemoryCard(models.Model):
    message = models.OneToOneField(Message, to_field="id", primary_key=True, on_delete=models.CASCADE,
                                   related_name="memory_card")
    activity = models.OneToOneField(Activity, null=True, on_delete=models.SET_NULL, related_name="memory_card")
    journal = models.OneToOneField(Activity, null=True, on_delete=models.SET_NULL, related_name="collected_card")
    date = models.DateField()
    # Before collection, one sealed sentence per member. Afterwards the signed journal
    # contributions own the text, so withdrawing either copy reaches both views.
    answers = models.JSONField(default=dict)
