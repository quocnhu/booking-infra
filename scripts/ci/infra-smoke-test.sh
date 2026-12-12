#!/usr/bin/env bash
set -euo pipefail

INFRA_DIR="${BOOKING_INFRA_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
cd "$INFRA_DIR"

if [ -f .env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

# Jenkins may only provide PUBLIC_BASE_URL. Derive the host from it when
# APP_DOMAIN is not set separately.
if [ -z "${APP_DOMAIN:-}" ]; then
  APP_DOMAIN="${PUBLIC_BASE_URL:-}"
  APP_DOMAIN="${APP_DOMAIN#*://}"
  APP_DOMAIN="${APP_DOMAIN%%/*}"
fi

: "${APP_DOMAIN:?APP_DOMAIN or PUBLIC_BASE_URL is required}"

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
