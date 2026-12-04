import time

from django.core.management.base import BaseCommand
from django.db import close_old_connections
from django.utils import timezone

from artmedia.comfy import ComfyUI
from artmedia.models import ArtTask
from artmedia.worker import process_one


class Command(BaseCommand):
    help = "Run the Memowe private illustration worker against a configured ComfyUI server."

    def add_arguments(self, parser):
        parser.add_argument("--once", action="store_true", help="Perform at most one ready queue transition.")
        parser.add_argument("--retry-failed", action="store_true", help="Requeue active failed illustrations first.")

    def handle(self, *args, **options):
        if options["retry_failed"]:
            ArtTask.objects.filter(active=True, status="failed").update(status="queued", error_code="",
                attempts=0, remote_id="", remote_started_at=None, lease=None, lease_until=None,
                available_at=timezone.now())
        provider = ComfyUI.configured()
        if provider is None:
            self.stdout.write("未配置本地 ComfyUI；绘图任务会保留，聊天与收藏可用。")
        while True:
            close_old_connections()
            progressed = process_one(provider)
            if options["once"]:
                break
            if not progressed:
                time.sleep(3 if provider else 30)
