#!/usr/bin/env bash
# 在项目根目录（含 compose.yaml 与 .env）执行。
# 备份 Postgres 逻辑转储与媒体卷到 BACKUP_DIR（默认 ./backups/<UTC戳>）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

if [[ ! -f compose.yaml ]]; then
  echo "compose.yaml not found in $ROOT" >&2
  exit 1
fi

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="${BACKUP_DIR:-$ROOT/backups/$STAMP}"
mkdir -p "$BACKUP_DIR"

echo "Backing up database to $BACKUP_DIR/db.dump"
docker compose exec -T db pg_dump -U memowe -d memowe -Fc > "$BACKUP_DIR/db.dump"

echo "Backing up media volume to $BACKUP_DIR/media.tar.gz"
# media 卷挂在 api 容器的 /data；媒体根是 /data/media
docker compose run --rm --no-deps -v "${BACKUP_DIR}:/backup" api \
  tar -C /data -czf /backup/media.tar.gz media

{
  echo "created_utc=$STAMP"
  echo "compose_project=$(basename "$ROOT")"
  docker compose ps
} > "$BACKUP_DIR/manifest.txt"

echo "Backup complete: $BACKUP_DIR"
ls -lh "$BACKUP_DIR"
