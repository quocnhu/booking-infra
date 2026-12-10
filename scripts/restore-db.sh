#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ $# -ne 1 ]; then
  echo "Usage: $0 <backup-file.dump>" >&2
  exit 1
fi

FILE="$1"
if [ ! -f "$FILE" ]; then
  echo "Backup file not found: $FILE" >&2
  exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a

: "${POSTGRES_USER:?POSTGRES_USER is required}"
: "${POSTGRES_DB:?POSTGRES_DB is required}"

SECRETS_DIR="${BOOKING_SECRETS_DIR:?BOOKING_SECRETS_DIR is required (outside the repository)}"
POSTGRES_PASSWORD_FILE="$SECRETS_DIR/booking-infra/postgres_password"
[ -f "$POSTGRES_PASSWORD_FILE" ] || {
  echo "$POSTGRES_PASSWORD_FILE is missing. Run ./scripts/deploy-infra.sh first." >&2
  exit 1
}

echo "WARNING: this replaces objects in database '$POSTGRES_DB'."
echo "         Stop the backend first: (cd ../application && docker compose stop backend)"
read -r -p "Type 'yes' to continue: " answer
[ "$answer" = "yes" ] || { echo "Aborted."; exit 1; }

PGPASSWORD="$(cat "$POSTGRES_PASSWORD_FILE")"
docker compose exec -T -e PGPASSWORD="$PGPASSWORD" postgres \
  pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" \
  --clean --if-exists --no-owner --no-privileges < "$FILE"

echo "Restore complete."
