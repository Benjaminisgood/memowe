#!/usr/bin/env bash
# 从 backup-volumes.sh 生成的目录恢复。用于空库/空媒体卷演练或灾难恢复。
# 用法：BACKUP_DIR=./backups/<stamp> ./deploy/scripts/restore-volumes.sh
# 警告：会覆盖当前数据库与媒体内容。不要对已有真实回忆的生产库盲目执行。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

if [[ -z "${BACKUP_DIR:-}" ]]; then
  echo "Set BACKUP_DIR to a directory produced by backup-volumes.sh" >&2
  exit 1
fi
if [[ ! -f "$BACKUP_DIR/db.dump" ]]; then
  echo "Missing $BACKUP_DIR/db.dump" >&2
  exit 1
fi

echo "Restoring database from $BACKUP_DIR/db.dump"
docker compose exec -T db pg_restore -U memowe -d memowe --clean --if-exists < "$BACKUP_DIR/db.dump"

if [[ -f "$BACKUP_DIR/media.tar.gz" ]]; then
  echo "Restoring media from $BACKUP_DIR/media.tar.gz"
  docker compose run --rm --no-deps -v "${BACKUP_DIR}:/backup" api \
    sh -c 'rm -rf /data/media && mkdir -p /data && tar -C /data -xzf /backup/media.tar.gz'
else
  echo "No media.tar.gz in backup; skipped media restore"
fi

echo "Restore finished. Check: curl -fsS \"https://\${MEMOWE_DOMAIN}/api/health\""
