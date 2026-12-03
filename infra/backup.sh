#!/usr/bin/env bash
# Backs up the WCalendar database to infra/backups (or $BACKUP_DIR).
#   ./backup.sh                 # writes backups/wcalendar-YYYYmmdd-HHMMSS.dump
#   BACKUP_KEEP=30 ./backup.sh  # keep the newest 30 dumps (default 14)
# Run from cron, e.g. daily at 03:17:
#   17 3 * * * cd /opt/wcalendar/infra && ./backup.sh >> backups/backup.log 2>&1
set -euo pipefail
cd "$(dirname "$0")"

# Reads one variable from .env without executing it (values may contain <, >, spaces).
env_value() { [ -f .env ] && grep -E "^$1=" .env | tail -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' || true; }
DB="$(env_value POSTGRES_DB)"; DB="${DB:-wcalendar}"
USER_NAME="$(env_value POSTGRES_USER)"; USER_NAME="${USER_NAME:-wcalendar}"
DIR="${BACKUP_DIR:-backups}"
KEEP="${BACKUP_KEEP:-14}"

mkdir -p "$DIR"
chmod 700 "$DIR"
file="$DIR/wcalendar-$(date -u +%Y%m%d-%H%M%S).dump"
tmp="$file.partial"

# Custom format: compressed, restorable with pg_restore, consistent snapshot.
docker compose exec -T db pg_dump -U "$USER_NAME" -d "$DB" --format=custom --no-owner > "$tmp"
# A dump that pg_restore cannot list is broken: keep the old ones.
docker compose exec -T db pg_restore --list < "$tmp" > /dev/null
mv "$tmp" "$file"
chmod 600 "$file"
echo "Backup written: $file ($(du -h "$file" | cut -f1))"

# Rotation: newest $KEEP dumps stay.
ls -1t "$DIR"/wcalendar-*.dump 2>/dev/null | tail -n +"$((KEEP + 1))" | xargs -r rm --
