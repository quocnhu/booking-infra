#!/usr/bin/env bash
set -euo pipefail

INFRA_DIR="${BOOKING_INFRA_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
cd "$INFRA_DIR"

: "${APP_DOMAIN:?APP_DOMAIN is required}"

NGINX_IP="$(getent hosts nginx | awk '{print $1; exit}')"
if [ -z "$NGINX_IP" ]; then
  echo "ERROR: could not resolve the nginx container on booking_net" >&2
  exit 1
fi

curl -kfsS --max-time 30 --resolve "${APP_DOMAIN}:443:${NGINX_IP}" \
  "https://${APP_DOMAIN}/.well-known/health" | grep -q ok

docker compose exec -T postgres \
  pg_isready -U "${POSTGRES_USER:-admin}" -d "${POSTGRES_DB:-booking_project}"

docker compose exec -T redis sh -c \
  'REDISCLI_AUTH="$(cat /run/secrets/redis_password)" redis-cli ping' | grep -q PONG

echo "Infrastructure smoke test passed for ${APP_DOMAIN}"
