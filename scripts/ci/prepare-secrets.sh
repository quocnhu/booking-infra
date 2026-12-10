#!/usr/bin/env bash
set -euo pipefail

ROOT="${WORKSPACE:-$(pwd)}"
SERVICE="${1:-backend}"
umask 077

SECRETS_DIR="${BOOKING_SECRETS_DIR:?BOOKING_SECRETS_DIR is required (outside the repository)}"

case "$SERVICE" in
  backend)
    : "${BACKEND_ENV_FILE:?BACKEND_ENV_FILE is required (Jenkins credential booking-backend-env)}"
    : "${GOOGLE_SA_FILE:?GOOGLE_SA_FILE is required (Jenkins credential booking-google-service-account)}"

    install -d -m 700 "$SECRETS_DIR" "$SECRETS_DIR/backend"
    chmod 700 "$SECRETS_DIR" "$SECRETS_DIR/backend"

    install -m 600 "$BACKEND_ENV_FILE" "$SECRETS_DIR/backend/app.env"
    install -m 600 "$GOOGLE_SA_FILE" "$SECRETS_DIR/backend/google-service-account.json"
    echo "Wrote $SECRETS_DIR/backend/app.env"
    echo "Wrote $SECRETS_DIR/backend/google-service-account.json"
    ;;
  frontend)
    echo "Frontend has no runtime secret files."
    ;;
  *)
    echo "Usage: $0 backend|frontend" >&2
    exit 1
    ;;
esac

echo "Runtime secrets are ready under $SECRETS_DIR"
