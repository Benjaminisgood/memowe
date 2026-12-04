import os
import secrets
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlsplit

from django.core.exceptions import ImproperlyConfigured

BASE_DIR = Path(__file__).resolve().parent.parent
DATABASE_URL = os.environ.get("DATABASE_URL", "")
DEBUG = os.environ.get("MEMOWE_DEBUG", "0") == "1"
SECRET_KEY = os.environ.get("MEMOWE_SECRET_KEY", "")
if DATABASE_URL and not SECRET_KEY:
    raise ImproperlyConfigured("Set MEMOWE_SECRET_KEY for your PostgreSQL deployment")
SECRET_KEY = SECRET_KEY or secrets.token_urlsafe(48)
ALLOWED_HOSTS = [host.strip() for host in os.environ.get(
    "MEMOWE_ALLOWED_HOSTS", "localhost,127.0.0.1,[::1],10.0.2.2,testserver"
).split(",") if host.strip()]

if DATABASE_URL:
    uri = urlsplit(DATABASE_URL)
    if uri.scheme not in {"postgresql", "postgres"} or not uri.path.lstrip("/"):
        raise ImproperlyConfigured("DATABASE_URL must name a PostgreSQL database")
    DATABASES = {"default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": unquote(uri.path.lstrip("/")),
        "USER": unquote(uri.username or ""),
        "PASSWORD": unquote(uri.password or ""),
        "HOST": uri.hostname or "",
        "PORT": uri.port or 5432,
        "OPTIONS": {key: values[-1] for key, values in parse_qs(uri.query).items()},
    }}
else:
    DATABASES = {"default": {
        "ENGINE": "django.db.backends.sqlite3",
        "NAME": os.environ.get("MEMOWE_SQLITE_PATH", BASE_DIR / "db.sqlite3"),
        "OPTIONS": {"timeout": 15, "transaction_mode": "IMMEDIATE"},
        "TEST": {"NAME": os.environ.get("MEMOWE_SQLITE_TEST_PATH")},
    }}

INSTALLED_APPS = ["django.contrib.contenttypes", "channels", "core", "artmedia"]
if os.environ.get("MEMOWE_CHILD_VISIT_PLUGIN", "1") == "1":
    INSTALLED_APPS.append("child_visit")
if os.environ.get("MEMOWE_CHAT_PLAY_PLUGINS", "1") == "1":
    INSTALLED_APPS.append("chat_play")
MIDDLEWARE = ["django.middleware.security.SecurityMiddleware", "django.middleware.common.CommonMiddleware"]
ROOT_URLCONF = "memowe.urls"
ASGI_APPLICATION = "memowe.asgi.application"
CHANNEL_LAYERS = {"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}}
DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"
USE_TZ = True
TIME_ZONE = "UTC"
APPEND_SLASH = False
MEDIA_ROOT = Path(os.environ.get("MEMOWE_MEDIA_ROOT", BASE_DIR / "private_media"))
DATA_UPLOAD_MAX_MEMORY_SIZE = 14 * 1024 * 1024
REST_FRAMEWORK = {"UNAUTHENTICATED_USER": None}
CHAT_AGENT_URL = os.environ.get("MEMOWE_CHAT_AGENT_URL", "")
CHAT_AGENT_MODEL = os.environ.get("MEMOWE_CHAT_AGENT_MODEL", "")
CHAT_AGENT_TOKEN = os.environ.get("MEMOWE_CHAT_AGENT_TOKEN", "")
