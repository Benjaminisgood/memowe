import time

from django.core.management.base import BaseCommand
from django.db import close_old_connections

from core.agent_turns import process_one


class Command(BaseCommand):
    help = "Process durable @AI chat requests"

    def add_arguments(self, parser):
        parser.add_argument("--once", action="store_true", help="Process at most one request")

    def handle(self, *args, **options):
        while True:
            close_old_connections()
            worked = process_one()
            if options["once"]:
                return
            if not worked:
                time.sleep(1)
