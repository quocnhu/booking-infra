#!/usr/bin/env bash
set -euo pipefail

# The CI pipeline provides non-secret configuration as environment variables
# from the Jenkinsfile. Do not read a host .env file.
export COMPOSE_DISABLE_ENV_FILE=1

INFRA_DIR="${BOOKING_INFRA_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"

if [ ! -f "$INFRA_DIR/compose.yaml" ]; then
  echo "ERROR: $INFRA_DIR/compose.yaml not found." >&2
  echo "The host checkout is required for Docker bind mounts." >&2
  exit 1
fi

for file in "$INFRA_DIR"/scripts/*.sh "$INFRA_DIR"/scripts/ci/*.sh; do
  bash -n "$file"
done
(cd "$INFRA_DIR" && docker compose config --quiet)
(cd "$INFRA_DIR" && docker compose -f jenkins-compose.yaml config --quiet)
echo "Infrastructure validation passed."
