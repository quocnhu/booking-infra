#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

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

PGPASSWORD="$(cat "$POSTGRES_PASSWORD_FILE")"
mkdir -p backups
STAMP="$(date +%Y%m%d-%H%M%S)"
FILE="backups/${POSTGRES_DB}-${STAMP}.dump"

docker compose exec -T -e PGPASSWORD="$PGPASSWORD" postgres \
  pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc > "$FILE"

chmod 600 "$FILE"
echo "Backup written: $FILE"
ls -lh "$FILE"
