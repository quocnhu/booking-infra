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

: "${BOOKING_SECRETS_DIR:?BOOKING_SECRETS_DIR is required (outside the repository)}"
: "${BOOKING_INFRA_DIR:?BOOKING_INFRA_DIR is required}"
: "${GITHUB_REPO_URL:?GITHUB_REPO_URL is required}"

INFRA_SECRETS="$BOOKING_SECRETS_DIR/booking-infra"
COMPOSE_FILE="${JENKINS_COMPOSE_FILE:-jenkins-compose.yaml}"
install -d -m 700 "$BOOKING_SECRETS_DIR" "$INFRA_SECRETS"
chmod 700 "$BOOKING_SECRETS_DIR" "$INFRA_SECRETS"

ensure_secret() {
  local name="$1"
  local env_var="$2"
  local requirement="${3:-required}"
  local file="$INFRA_SECRETS/$name"

  if [ -s "$file" ]; then
    chmod 600 "$file"
    echo "Using existing $file"
    return 0
  fi

  local value="${!env_var:-}"
  if [ -n "$value" ]; then
    printf '%s' "$value" > "$file"
    chmod 600 "$file"
    echo "Wrote $file from $env_var"
    return 0
  fi

  if [ "$requirement" = "required" ]; then
    echo "Missing required secret: $file" >&2
    echo "Create it with mode 600, or export $env_var for the first bootstrap." >&2
    exit 1
  fi

  : > "$file"
  chmod 600 "$file"
  echo "Optional secret is empty: $file" >&2
}

ensure_secret jenkins_admin_password JENKINS_ADMIN_PASSWORD optional
ensure_secret booking_webhook_token BOOKING_WEBHOOK_TOKEN optional
ensure_secret dockerhub_token DOCKERHUB_TOKEN optional

if ! docker network inspect booking_net >/dev/null 2>&1; then
  docker network create booking_net
fi

mapfile -t OLD_JENKINS < <(
  docker ps -aq \
    --filter label=com.docker.compose.project=booking-infra \
    --filter label=com.docker.compose.service=jenkins 2>/dev/null || true
)
if [ "${#OLD_JENKINS[@]}" -gt 0 ]; then
  echo "Removing legacy Jenkins container from the booking-infra project..."
  docker rm -f "${OLD_JENKINS[@]}"
fi

docker compose -f "$COMPOSE_FILE" config --quiet
docker compose -f "$COMPOSE_FILE" pull jenkins
docker compose -f "$COMPOSE_FILE" up -d --wait --wait-timeout 300 jenkins

docker compose -f "$COMPOSE_FILE" ps
echo
echo "Jenkins is up: ${JENKINS_BASE_URL:-http://127.0.0.1:8082/}"
echo "Open it and complete the setup wizard to create the admin account."
echo "For the CLI helper scripts, save that admin password to:"
echo "  $BOOKING_SECRETS_DIR/booking-infra/jenkins_admin_password"
echo "Then add credentials in the Jenkins UI and run ./scripts/create-jenkins-job.sh"