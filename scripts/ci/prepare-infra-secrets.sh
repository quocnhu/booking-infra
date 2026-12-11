#!/usr/bin/env bash
set -euo pipefail
umask 077

: "${BOOKING_SECRETS_DIR:-/srv/booking/secrets}"

INFRA_SECRETS="$BOOKING_SECRETS_DIR/booking-infra"
install -d -m 700 "$BOOKING_SECRETS_DIR" "$INFRA_SECRETS"
chmod 700 "$BOOKING_SECRETS_DIR" "$INFRA_SECRETS"

write_secret() {
  local name="$1"
  local var="$2"
  local required="${3:-required}"
  local value="${!var:-}"

  if [ -z "$value" ]; then
    if [ "$required" = "optional" ]; then
      : > "$INFRA_SECRETS/$name"
      chmod 600 "$INFRA_SECRETS/$name"
      echo "Optional secret is empty: $INFRA_SECRETS/$name"
      return 0
    fi
    echo "ERROR: $var is empty; cannot write $INFRA_SECRETS/$name" >&2
    exit 1
  fi

  printf '%s' "$value" > "$INFRA_SECRETS/$name"
  chmod 600 "$INFRA_SECRETS/$name"
  echo "Wrote $INFRA_SECRETS/$name"
}

write_secret postgres_password POSTGRES_PASSWORD
write_secret redis_password REDIS_PASSWORD
write_secret jenkins_admin_password JENKINS_ADMIN_PASSWORD
write_secret booking_webhook_token BOOKING_WEBHOOK_TOKEN optional
write_secret seed_admin_password SEED_ADMIN_PASSWORD
write_secret dockerhub_token DOCKERHUB_TOKEN

echo "Infrastructure secrets are ready under $INFRA_SECRETS"
