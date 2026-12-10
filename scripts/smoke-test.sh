#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

set -a
# shellcheck disable=SC1091
. ./.env
set +a

: "${APP_DOMAIN:?APP_DOMAIN is required}"

BASE="https://${APP_DOMAIN}"

curl -fsS --max-time 30 "$BASE/.well-known/health" | grep -q ok
curl -fsS --max-time 30 "$BASE/" >/dev/null
curl -fsS --max-time 30 "$BASE/api/company-profile/public" >/dev/null

echo "Smoke test passed for $BASE"
