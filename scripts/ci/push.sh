#!/usr/bin/env bash
set -euo pipefail

SERVICE="${1:-}"
: "${DOCKERHUB_USER:?DOCKERHUB_USER is required}"
: "${DOCKERHUB_TOKEN:?DOCKERHUB_TOKEN is required (Jenkins credential dockerhub-token)}"

VERSION="${VERSION:-build-${BUILD_NUMBER:-local}}"
BACKEND_REPO="${DOCKERHUB_BACKEND_REPO:-booking-backend}"
FRONTEND_REPO="${DOCKERHUB_FRONTEND_REPO:-booking-frontend}"
BACKEND_IMAGE="$DOCKERHUB_USER/$BACKEND_REPO"
FRONTEND_IMAGE="$DOCKERHUB_USER/$FRONTEND_REPO"

printf '%s' "$DOCKERHUB_TOKEN" | docker login -u "$DOCKERHUB_USER" --password-stdin

case "$SERVICE" in
  backend)
    docker push "$BACKEND_IMAGE:latest"
    docker push "$BACKEND_IMAGE:$VERSION"
    ;;
  frontend)
    docker push "$FRONTEND_IMAGE:latest"
    docker push "$FRONTEND_IMAGE:$VERSION"
    ;;
  *)
    echo "Usage: $0 backend|frontend" >&2
    exit 1
    ;;
esac
