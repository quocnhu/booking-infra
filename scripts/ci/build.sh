#!/usr/bin/env bash
set -euo pipefail

ROOT="${WORKSPACE:-$(pwd)}"
cd "$ROOT"

SERVICE="${1:-}"
: "${DOCKERHUB_USER:?DOCKERHUB_USER is required}"

VERSION="${VERSION:-build-${BUILD_NUMBER:-local}}"
BACKEND_REPO="${DOCKERHUB_BACKEND_REPO:-booking-backend}"
FRONTEND_REPO="${DOCKERHUB_FRONTEND_REPO:-booking-frontend}"
BACKEND_IMAGE="$DOCKERHUB_USER/$BACKEND_REPO"
FRONTEND_IMAGE="$DOCKERHUB_USER/$FRONTEND_REPO"

case "$SERVICE" in
  backend)
    echo "Building $BACKEND_IMAGE:latest and :$VERSION"
    docker build \
      -t "$BACKEND_IMAGE:latest" \
      -t "$BACKEND_IMAGE:$VERSION" \
      ./application/backend
    ;;
  frontend)
    : "${PUBLIC_BASE_URL:?PUBLIC_BASE_URL is required to build the frontend}"
    echo "Building $FRONTEND_IMAGE:latest and :$VERSION"
    docker build \
      --build-arg "NEXT_PUBLIC_API_URL=$PUBLIC_BASE_URL/api" \
      --build-arg "NEXT_PUBLIC_SOCKET_URL=$PUBLIC_BASE_URL" \
      --build-arg "NEXT_PUBLIC_SITE_URL=$PUBLIC_BASE_URL" \
      --build-arg "NEXT_PUBLIC_GOOGLE_CLIENT_ID=${NEXT_PUBLIC_GOOGLE_CLIENT_ID:-}" \
      -t "$FRONTEND_IMAGE:latest" \
      -t "$FRONTEND_IMAGE:$VERSION" \
      ./application/frontend
    ;;
  *)
    echo "Usage: $0 backend|frontend" >&2
    exit 1
    ;;
esac
