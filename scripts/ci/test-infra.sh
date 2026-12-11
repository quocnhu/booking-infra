#!/usr/bin/env bash
set -euo pipefail

INFRA_DIR="${BOOKING_INFRA_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"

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
