#!/usr/bin/env bash
set -euo pipefail

export COMPOSE_DISABLE_ENV_FILE=1

INFRA_DIR="${BOOKING_INFRA_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
cd "$INFRA_DIR"

if ! docker network inspect booking_net >/dev/null 2>&1; then
  docker network create booking_net
fi

echo "Updating infrastructure services (Jenkins is not recreated by CI)"
docker compose pull postgres redis certbot cloudflared cloudflared-admin
docker compose up -d --wait --wait-timeout 300 postgres redis nginx certbot cloudflared cloudflared-admin
docker compose ps
