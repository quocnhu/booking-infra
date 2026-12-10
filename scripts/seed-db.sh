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
INFRA_SECRETS="$SECRETS_DIR/booking-infra"
for f in "$INFRA_SECRETS/postgres_password" "$INFRA_SECRETS/seed_admin_password"; do
  if [ ! -f "$f" ]; then
    echo "Missing $f. Run ./scripts/deploy-infra.sh first." >&2
    exit 1
  fi
done

if [ ! -d ../application/backend/prisma ]; then
  echo "../application/backend/prisma not found; cannot build the seed image." >&2
  exit 1
fi

BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

cp db-init/Dockerfile db-init/package.json "$BUILD_DIR"/
cp -a ../application/backend/prisma "$BUILD_DIR/prisma"
# booking-infra owns the production master-data seed. Overlay its files on top
# of the backend schema/migrations so `prisma db seed` runs seed-infra.ts.
cp -a db-init/prisma/. "$BUILD_DIR/prisma/"

echo "Building booking-db-init:local..."
docker build -t booking-db-init:local "$BUILD_DIR"

echo "Waiting for PostgreSQL..."
docker compose up -d postgres
until docker compose exec -T postgres \
  pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null 2>&1; do
  sleep 2
done

echo "Running Prisma migrate + seed..."
docker compose --profile init run --rm db-init

echo "First-time database initialization complete."
