#!/usr/bin/env bash
set -euo pipefail
umask 077

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ ! -f .env ]; then
  echo "booking-infra/.env not found. Copy .env.example and fill it first." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a

SECRETS_DIR="${BOOKING_SECRETS_DIR:?BOOKING_SECRETS_DIR is required (outside the repository)}"
export BOOKING_SECRETS_DIR="$SECRETS_DIR"
INFRA_SECRETS="$SECRETS_DIR/booking-infra"
install -d -m 700 "$SECRETS_DIR" "$INFRA_SECRETS" "$SECRETS_DIR/application"
chmod 700 "$SECRETS_DIR" "$INFRA_SECRETS" "$SECRETS_DIR/application"

write_secret() {
  local name="$1"
  local value="$2"
  printf '%s' "$value" > "$INFRA_SECRETS/$name"
  chmod 600 "$INFRA_SECRETS/$name"
}

# Existing secret files are the source of truth. The matching environment
# variable is only a first-time bootstrap fallback so .env can stay non-secret.
ensure_secret() {
  local name="$1"
  local env_var="$2"
  local requirement="${3:-required}"
  local file="$INFRA_SECRETS/$name"

  if [ -s "$file" ] && grep -q '[^[:space:]]' "$file"; then
    chmod 600 "$file"
    echo "Using existing $file"
    return 0
  fi

  local value="${!env_var:-}"
  if [ -n "$value" ]; then
    write_secret "$name" "$value"
    echo "Wrote $file from $env_var"
    return 0
  fi

  if [ "$requirement" = "required" ]; then
    echo "Missing required secret: $file" >&2
    echo "Create the file with mode 600, or export $env_var for the first bootstrap." >&2
    exit 1
  fi

  : > "$file"
  chmod 600 "$file"
  echo "Optional secret is empty: $file" >&2
}

ensure_secret postgres_password POSTGRES_PASSWORD
ensure_secret redis_password REDIS_PASSWORD
ensure_secret jenkins_admin_password JENKINS_ADMIN_PASSWORD
ensure_secret booking_webhook_token BOOKING_WEBHOOK_TOKEN
ensure_secret seed_admin_password SEED_ADMIN_PASSWORD
ensure_secret dockerhub_token DOCKERHUB_TOKEN optional
ensure_secret github_token GITHUB_TOKEN optional

chmod 600 "$INFRA_SECRETS"/* 2>/dev/null || true

CLOUDFLARE_TOKEN_FILE="$INFRA_SECRETS/cloudflare_tunnel_token"
if [ ! -s "$CLOUDFLARE_TOKEN_FILE" ] && [ -n "${CLOUDFLARE_TUNNEL_TOKEN:-}" ]; then
  printf '%s' "$CLOUDFLARE_TUNNEL_TOKEN" > "$CLOUDFLARE_TOKEN_FILE"
  chmod 600 "$CLOUDFLARE_TOKEN_FILE"
  echo "Wrote $CLOUDFLARE_TOKEN_FILE from CLOUDFLARE_TUNNEL_TOKEN"
fi

SERVICES=(postgres redis nginx certbot)
if [ -s "$CLOUDFLARE_TOKEN_FILE" ]; then
  SERVICES+=(cloudflared)
else
  echo "WARNING: $CLOUDFLARE_TOKEN_FILE is missing; skipping cloudflared." >&2
fi

CLOUDFLARE_ADMIN_TOKEN_FILE="$INFRA_SECRETS/cloudflare_admin_tunnel_token"
if [ -s "$CLOUDFLARE_ADMIN_TOKEN_FILE" ]; then
  SERVICES+=(cloudflared-admin)
else
  echo "WARNING: $CLOUDFLARE_ADMIN_TOKEN_FILE is missing; skipping cloudflared-admin." >&2
fi

mkdir -p backups

if ! docker network inspect booking_net >/dev/null 2>&1; then
  docker network create booking_net
fi

docker compose config --quiet

docker compose pull postgres redis certbot
if printf '%s\n' "${SERVICES[@]}" | grep -qx cloudflared; then
  docker compose pull cloudflared
fi
docker compose build --pull nginx
docker compose up -d --wait --wait-timeout 300 "${SERVICES[@]}"

docker compose ps
echo
echo "Infrastructure is up."
echo "Jenkins is deployed separately with ./scripts/deploy-jenkins.sh"
echo "Next: ./scripts/create-jenkins-job.sh"
