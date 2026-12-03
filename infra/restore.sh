#!/usr/bin/env bash
# Restores a dump made by backup.sh. REPLACES all current WCalendar data.
#   ./restore.sh backups/wcalendar-20261203-031700.dump
#   ./restore.sh --yes backups/...dump    # no confirmation (scripts, CI)
set -euo pipefail
cd "$(dirname "$0")"

yes=false
if [ "${1:-}" = "--yes" ]; then yes=true; shift; fi
file="${1:?Usage: ./restore.sh [--yes] backups/wcalendar-....dump}"
[ -f "$file" ] || { echo "No such file: $file" >&2; exit 1; }

# Reads one variable from .env without executing it (values may contain <, >, spaces).
env_value() { [ -f .env ] && grep -E "^$1=" .env | tail -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' || true; }
DB="$(env_value POSTGRES_DB)"; DB="${DB:-wcalendar}"
USER_NAME="$(env_value POSTGRES_USER)"; USER_NAME="${USER_NAME:-wcalendar}"

if ! $yes; then
  read -r -p "Replace ALL data in database '$DB' with $file? Type 'yes': " answer
  [ "$answer" = "yes" ] || { echo "Cancelled."; exit 1; }
fi

docker compose exec -T db pg_restore --list < "$file" > /dev/null

echo "Stopping the API..."
docker compose stop api
docker compose up -d --wait db

echo "Recreating database $DB..."
docker compose exec -T db psql -U "$USER_NAME" -d postgres -v ON_ERROR_STOP=1 \
  -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$DB' AND pid <> pg_backend_pid();" \
  -c "DROP DATABASE IF EXISTS \"$DB\";" \
  -c "CREATE DATABASE \"$DB\" OWNER \"$USER_NAME\";"
docker compose exec -T db pg_restore -U "$USER_NAME" -d "$DB" --no-owner --exit-on-error < "$file"

echo "Starting the API..."
docker compose up -d --wait api
echo "Restored from $file."
