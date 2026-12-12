#!/usr/bin/env bash
set -euo pipefail

export COMPOSE_DISABLE_ENV_FILE=1

INFRA_DIR="${BOOKING_INFRA_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
cd "$INFRA_DIR"

echo "Building nginx image"
docker compose build --pull nginx
