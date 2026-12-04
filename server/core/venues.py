"""The two members' shop, task hall, museum and shared relationship score."""
import hashlib
import io
from functools import partial
from pathlib import PureWindowsPath

from django.db.models import F, Sum
from django.utils import timezone
from rest_framework import serializers

from memowe.responses import PrivateFileResponse
from . import glb
from .api import Identified, Problem, Unchanged, endpoint, parsed
from .models import CoupleTask, FeelingChange, Member, Message, MuseumExhibit, PurchasedItem, ShopListing


venue_endpoint = partial(endpoint, versioned=True)


class VenueInput(Identified):
    title = serializers.CharField(max_length=100)
    description = serializers.CharField(max_length=1200, allow_blank=True, default="")


class ListingInput(VenueInput):
    price = serializers.IntegerField(min_value=1, max_value=10000)
    growth = serializers.IntegerField(min_value=0, max_value=10000, default=0)


class TaskInput(VenueInput):
    reward = serializers.IntegerField(min_value=1, max_value=10000)


class FeelingInput(Identified):
    amount = serializers.IntegerField(min_value=1, max_value=10000)
    reason = serializers.CharField(max_length=500, allow_blank=True, default="")


def shared_growth(space):
    used = PurchasedItem.objects.filter(owner__space=space, used_at__isnull=False)
    additions = used.aggregate(total=Sum("listing__growth"))["total"] or 0
    deductions = FeelingChange.objects.filter(space=space).aggregate(total=Sum("amount"))["total"] or 0
    return space.activities.filter(co_created=True).count() + additions - deductions


def fields(obj, *names):
    return {"id": obj.id, **{name: getattr(obj, name) for name in names}}


def task_data(task):
    status = "done" if task.completed_at is not None else "accepted" if task.assignee_id else "open"
    return {**fields(task, "title", "description", "author_id", "reward", "assignee_id", "completed_at"), "status": status}


def exhibit_data(exhibit):
    model = ({"name": exhibit.file_name, "size": exhibit.size, "sha256": exhibit.sha256} if exhibit.sha256 else None)
    return {**fields(exhibit, "title", "description", "author_id"), "model": model}


def venue_state(space, *, personal=None):
    """Also used in archives. Personal exports retain authored work and one's own inventory."""
    authors = {"space": space, **({"author": personal} if personal else {})}
    inventory = PurchasedItem.objects.filter(owner__space=space).select_related("listing").order_by("-purchased_at", "id")
    if personal:
        inventory = inventory.filter(owner=personal)
    inventory_data = []
    for item in inventory:
        data = fields(item, "listing_id", "owner_id", "used_at", "purchased_at")
        data.update(price=item.listing.price, growth=item.listing.growth)
        if not personal or item.listing.author_id == personal.id:
            data.update(title=item.listing.title, description=item.listing.description)
        inventory_data.append(data)
    changes = FeelingChange.objects.filter(**authors).order_by("-created_at", "id")
    return {
        "listings": list(ShopListing.objects.filter(**authors, withdrawn=False).values(
            "id", "author_id", "title", "description", "price", "growth")),
        "inventory": inventory_data,
        "tasks": [task_data(task) for task in CoupleTask.objects.filter(**authors, withdrawn=False)],
        "exhibits": [exhibit_data(exhibit) for exhibit in MuseumExhibit.objects.filter(
            **authors, withdrawn=False).defer("content", "base_content", "parts")],
        "feelings": [{**fields(change, "author_id", "reason", "created_at"), "amount": -change.amount}
                     for change in changes],
    }


def record(model, member, data, *, binary=None):
    # The space lock serializes independent mobile clients. The primary key serializes
    # an offline retry across spaces without allowing another user to take over the ID.
    rows = model.objects
    if model is MuseumExhibit:
        rows = rows.defer("content", "base_content", "parts")
    prior = rows.filter(pk=data["id"]).first()
    if prior:
        if prior.author_id != member.id or any(getattr(prior, k) != v for k, v in data.items()):
            raise Problem("这个操作编号已用于另一条记录", 409)
        return Unchanged(id=prior.id)
    created = model.objects.create(space=member.space, author=member, **data, **(binary or {}))
    return {"id": created.id}


def lookup(model, member, key, *, include_withdrawn=False):
    rows = model.objects.filter(pk=key, space=member.space)
    if model is MuseumExhibit:
        rows = rows.defer("content", "base_content", "parts")
    if not include_withdrawn:
        rows = rows.filter(withdrawn=False)
    obj = rows.first()
    if obj is None:
        raise Problem("这条记录已撤下或不存在", 404)
    return obj


def withdraw(model, member, key):
    obj = lookup(model, member, key, include_withdrawn=True)
    if obj.author_id != member.id:
        raise Problem("只有发布者可以撤下", 403)
    if isinstance(obj, CoupleTask) and obj.assignee_id:
        raise Problem("伴侣已经接取了任务", 409)
    if obj.withdrawn:
        return Unchanged()
    obj.withdrawn = True
    changed = ["withdrawn"]
    if isinstance(obj, MuseumExhibit):
        Message.objects.filter(exhibit=obj, is_edit_notice=True).update(text="", withdrawn=True)
        obj.content = None
        obj.base_content = None
        obj.parts = None
        changed.extend(("content", "base_content", "parts"))
    obj.save(update_fields=changed)
    if isinstance(obj, MuseumExhibit):
        from .agent_turns import recheck_records
        recheck_records(member.space, {f"candidate-exhibit/{obj.id}"})
    return {}


@venue_endpoint("POST")
def listings(request, member):
    return record(ShopListing, member, parsed(ListingInput, request))


@venue_endpoint("DELETE")
def listing_detail(request, member, key):
    return withdraw(ShopListing, member, key)


@venue_endpoint("POST")
def buy(request, member, key):
    purchase_id = parsed(Identified, request)["id"]
    previous = PurchasedItem.objects.filter(pk=purchase_id).first()
    if previous:
        if previous.owner_id != member.id or previous.listing_id != key:
            raise Problem("这个购买编号已使用", 409)
        return Unchanged(id=previous.id)
    listing = lookup(ShopListing, member, key)
    if listing.author_id == member.id:
        raise Problem("可以购买伴侣上架的商品", 403)
    debited = Member.objects.filter(pk=member.id, coins__gte=listing.price).update(coins=F("coins") - listing.price)
    if not debited:
        raise Problem("自己的恋爱币余额不足", 409)
    Member.objects.filter(pk=listing.author_id).update(coins=F("coins") + listing.price)
    item = PurchasedItem.objects.create(id=purchase_id, listing=listing, owner=member)
    return {"id": item.id}


@venue_endpoint("POST")
def use(request, member, key):
    item = PurchasedItem.objects.filter(pk=key, owner__space=member.space).first()
    if item is None:
        raise Problem("道具不存在", 404)
    if item.owner_id != member.id:
        raise Problem("只能使用自己购买的道具", 403)
    if item.used_at is not None:
        return Unchanged(id=item.id)
    item.used_at = timezone.now()
    item.save(update_fields=["used_at"])
    return {"id": item.id}


@venue_endpoint("POST")
def tasks(request, member):
    return record(CoupleTask, member, parsed(TaskInput, request))


@venue_endpoint("DELETE")
def task_detail(request, member, key):
    return withdraw(CoupleTask, member, key)


@venue_endpoint("POST")
def accept_task(request, member, key):
    task = lookup(CoupleTask, member, key)
    if task.author_id == member.id:
        raise Problem("这个任务留给伴侣接取", 403)
    if task.assignee_id == member.id:
        return Unchanged(task_data(task))
    if task.assignee_id is not None:
        raise Problem("任务已经被接取", 409)
    task.assignee = member
    task.save(update_fields=["assignee"])
    return task_data(task)


@venue_endpoint("POST")
def complete_task(request, member, key):
    task = lookup(CoupleTask, member, key)
    if task.author_id == member.id:
        raise Problem("只能完成伴侣发布的任务", 403)
    if task.assignee_id != member.id:
        raise Problem("请先接取任务", 409)
    if task.completed_at is not None:
        return Unchanged(task_data(task))
    task.completed_at = timezone.now()
    task.save(update_fields=["completed_at"])
    Member.objects.filter(pk=member.id).update(coins=F("coins") + task.reward)
    return task_data(task)


@venue_endpoint("POST")
def feelings(request, member):
    data = parsed(FeelingInput, request)
    if not FeelingChange.objects.filter(pk=data["id"]).exists() and data["amount"] > shared_growth(member.space):
        raise Problem("共同情感值不足以减少这么多", 409)
    return record(FeelingChange, member, data)


def exhibit_upload(request):
    if request.content_type != "multipart/form-data":
        return parsed(VenueInput, request), None
    form = VenueInput(data=request.POST)
    if not form.is_valid():
        raise Problem("请填写有效的展品编号、名称与说明")
    uploads = request.FILES.getlist("file")
    if len(uploads) > 1 or set(request.FILES) - {"file"}:
        raise Problem("每个展品只可上传一个 GLB 模型")
    return form.validated_data, uploads[0] if uploads else None


@venue_endpoint("POST")
def exhibits(request, member):
    data, upload = exhibit_upload(request)
    content = None
    if upload is not None:
        if upload.size > glb.MAX_BYTES:
            raise Problem("GLB 文件不能超过 12 MiB", 413)
        content = upload.read()
        try:
            glb.validate_glb(content)
        except ValueError as exc:
            raise Problem(str(exc)) from exc
        data.update(file_name="".join(c for c in PureWindowsPath(upload.name).name if c.isprintable())[:180],
                    size=len(content), sha256=hashlib.sha256(content).hexdigest())
    else:
        data.update(file_name="", size=0, sha256="")
    return record(MuseumExhibit, member, data, binary={"content": content})


@venue_endpoint("DELETE")
def exhibit_detail(request, member, key):
    return withdraw(MuseumExhibit, member, key)


@endpoint("GET")
def exhibit_model(request, member, key):
    exhibit = lookup(MuseumExhibit, member, key)
    if not exhibit.sha256:
        raise Problem("这个展品没有模型", 404)
    response = PrivateFileResponse(io.BytesIO(bytes(exhibit.content)), filename=exhibit.file_name,
                                   content_type="model/gltf-binary")
    response["ETag"] = '"' + exhibit.sha256 + '"'
    return response
