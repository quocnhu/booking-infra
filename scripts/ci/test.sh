#!/usr/bin/env bash
set -euo pipefail

SERVICE="${1:-}"
ROOT="${WORKSPACE:-$(pwd)}"

case "$SERVICE" in
  backend)
    cd "$ROOT"
    echo "Testing backend (Jest)"
    docker build --target build -t booking-backend-test:ci ./application/backend
    docker run --rm booking-backend-test:ci npm test -- --runInBand
    ;;

  frontend)
    cd "$ROOT"
    : "${PUBLIC_BASE_URL:?PUBLIC_BASE_URL is required to test the frontend}"
    echo "Testing frontend (production compile)"
    docker build --target build \
      --build-arg "NEXT_PUBLIC_API_URL=$PUBLIC_BASE_URL/api" \
      --build-arg "NEXT_PUBLIC_SOCKET_URL=$PUBLIC_BASE_URL" \
      --build-arg "NEXT_PUBLIC_SITE_URL=$PUBLIC_BASE_URL" \
      --build-arg "NEXT_PUBLIC_GOOGLE_CLIENT_ID=${NEXT_PUBLIC_GOOGLE_CLIENT_ID:-}" \
      -t booking-frontend-test:ci \
      ./application/frontend
    ;;

  infra)
    INFRA_DIR="${BOOKING_INFRA_DIR:-$ROOT/booking-infra}"
    if [ ! -f "$INFRA_DIR/.env" ]; then
      echo "ERROR: $INFRA_DIR/.env not found." >&2
      exit 1
    fi
    for file in "$INFRA_DIR"/scripts/*.sh "$INFRA_DIR"/scripts/ci/*.sh; do
      bash -n "$file"
    done
    (cd "$INFRA_DIR" && docker compose config --quiet)
    (cd "$INFRA_DIR" && docker compose -f jenkins-compose.yaml config --quiet)
    echo "Infrastructure validation passed."
    ;;

  *)
    echo "Usage: $0 backend|frontend|infra" >&2
    exit 1
    ;;
esac
