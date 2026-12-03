#!/usr/bin/env bash
# End-to-end check of backup.sh and restore.sh (used by CI): creates data,
# backs it up, wipes the database volume, restores and checks the data is back.
# DESTROYS the stack's data: run only on a test machine with a throwaway .env.
set -euo pipefail
cd "$(dirname "$0")"
[ -f .env ] || { echo "Create a throwaway .env first (cp .env.example .env)." >&2; exit 1; }
# Reads one variable from .env without executing it (values may contain <, >, spaces).
env_value() { [ -f .env ] && grep -E "^$1=" .env | tail -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' || true; }
port="$(env_value API_LOCAL_PORT)"
api="http://127.0.0.1:${port:-8080}/api/v1"
email="backup-$(date +%s)@example.test"
password="backup-test-password"

json() { python3 -c "import json,sys; print(json.load(sys.stdin)$1)"; }
login() {
  curl -fsS -X POST "$api/auth/login" -H 'Content-Type: application/json' \
    -d "{\"email\":\"$email\",\"password\":\"$password\",\"deviceName\":\"backup test\"}" | json "['accessToken']"
}

cleanup() { docker compose down -v --remove-orphans > /dev/null 2>&1 || true; }
trap cleanup EXIT

docker compose up -d --wait
token=$(curl -fsS -X POST "$api/auth/register" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$email\",\"password\":\"$password\",\"displayName\":\"Backup\",\"deviceName\":\"backup test\"}" \
  | json "['accessToken']")
curl -fsS -X POST "$api/calendars" -H "Authorization: Bearer $token" -H 'Content-Type: application/json' \
  -H "Idempotency-Key: $(python3 -c 'import uuid; print(uuid.uuid4())')" \
  -d '{"name":"Backup test","colorHex":"#20A66A"}' > /dev/null

BACKUP_DIR=backups-test ./backup.sh
dump=$(ls -1t backups-test/wcalendar-*.dump | head -1)

echo "Wiping the database volume..."
docker compose down -v
docker compose up -d --wait
if login > /dev/null 2>&1; then echo "The wipe did not remove the account" >&2; exit 1; fi

./restore.sh --yes "$dump"
token=$(login)
names=$(curl -fsS "$api/calendars" -H "Authorization: Bearer $token" | json "")
case "$names" in
  *"Backup test"*) echo "OK: data restored from $dump" ;;
  *) echo "Restored data is missing: $names" >&2; exit 1 ;;
esac
rm -rf backups-test
