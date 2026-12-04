import time

from django.core.management.base import BaseCommand
from django.db import close_old_connections

from core.push import configured, process_one


class Command(BaseCommand):
    help = "Send optional notifications queued by the chat API"

    def add_arguments(self, parser):
        parser.add_argument("--once", action="store_true", help="Process at most one notification")

    def handle(self, *args, **options):
        self.stdout.write("Configured notification providers: " + (", ".join(configured()) or "none"))
        while True:
            close_old_connections()
            worked = process_one()
            if options["once"]:
                return
            if not worked:
                time.sleep(2)
