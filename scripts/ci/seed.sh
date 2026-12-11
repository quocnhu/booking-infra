#!/usr/bin/env bash
# Build the db-init image from the latest application Prisma schema/migrations
# plus the infrastructure seed files, then run Prisma migrate + seed.
#
# Used by the Jenkins "Seed database" stage (parameter SEED_DATA=true).
# The local equivalent is scripts/seed-db.sh.
set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
INFRA_DIR="${BOOKING_INFRA_DIR:-$INFRA_REPO_ROOT}"
APP_REPO_URL="${APP_REPO_URL:-https://github.com/quocnhu/bookingapplication.git}"
APP_REPO_REF="${APP_REPO_REF:-main}"

: "${BOOKING_SECRETS_DIR:?BOOKING_SECRETS_DIR is required}"

if [ ! -f "$INFRA_DIR/compose.yaml" ]; then
  echo "ERROR: $INFRA_DIR/compose.yaml not found." >&2
  exit 1
fi
if [ ! -f "$INFRA_DIR/.env" ]; then
  echo "ERROR: $INFRA_DIR/.env not found." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1091
. "$INFRA_DIR/.env"
set +a

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Cloning $APP_REPO_URL ($APP_REPO_REF) for the Prisma schema and migrations..."
git clone --depth 1 --branch "$APP_REPO_REF" "$APP_REPO_URL" "$TMP_DIR/application"

BUILD_DIR="$TMP_DIR/db-init-build"
mkdir -p "$BUILD_DIR"
cp "$INFRA_REPO_ROOT/db-init/Dockerfile" "$BUILD_DIR/Dockerfile"
cp "$INFRA_REPO_ROOT/db-init/package.json" "$BUILD_DIR/package.json"
cp -a "$TMP_DIR/application/backend/prisma" "$BUILD_DIR/prisma"

# Overlay the infrastructure seed script and seed assets on top of the app
# schema/migrations. The db-init Dockerfile then generates the Prisma client
# and `prisma db seed` runs seed-infra.ts.
cp -a "$INFRA_REPO_ROOT/db-init/prisma/." "$BUILD_DIR/prisma/"

echo "Building booking-db-init:local..."
docker build -t booking-db-init:local "$BUILD_DIR"

cd "$INFRA_DIR"

echo "Ensuring PostgreSQL is up..."
docker compose up -d postgres

for _ in $(seq 1 60); do
  if docker compose exec -T postgres pg_isready \
    -U "${POSTGRES_USER:-admin}" \
    -d "${POSTGRES_DB:-booking_project}" >/dev/null 2>&1; then
    echo "PostgreSQL is ready."
    break
  fi
  sleep 2
done

echo "Running Prisma migrate + seed..."
docker compose --profile init run --rm db-init

if docker compose ps --status running --services 2>/dev/null | grep -qx redis; then
  echo "Flushing Redis cache..."
  docker compose exec -T redis sh -c \
    'REDISCLI_AUTH="$(cat /run/secrets/redis_password)" redis-cli FLUSHDB' >/dev/null
fi

echo "Database seed complete."
