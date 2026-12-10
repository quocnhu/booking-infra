#!/usr/bin/env bash
set -euo pipefail

ROOT="${WORKSPACE:-$(pwd)}"
: "${DOCKERHUB_USER:?DOCKERHUB_USER is required}"

VERSION="${VERSION:-build-${BUILD_NUMBER:-local}}"
BACKEND_REPO="${DOCKERHUB_BACKEND_REPO:-booking-backend}"
export BACKEND_IMAGE="$DOCKERHUB_USER/$BACKEND_REPO:$VERSION"

cd "$ROOT/application"

echo "Running Prisma migrations with $BACKEND_IMAGE"
docker compose -f compose.yaml run --rm --no-deps backend \
  node -r dotenv/config -e \
  "const {execFileSync}=require('child_process');execFileSync('npx',['prisma','migrate','deploy'],{stdio:'inherit'});"
