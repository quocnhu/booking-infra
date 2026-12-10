#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [ ! -f .env ]; then
  echo "booking-infra/.env not found" >&2
  exit 1
fi

set -a
# shellcheck disable=SC1091
. ./.env
set +a

DRY_RUN=0
if [ "${1:-}" = "--dry-run" ]; then
  DRY_RUN=1
fi

SECRETS_DIR="${BOOKING_SECRETS_DIR:?BOOKING_SECRETS_DIR is required (outside the repository)}"
INFRA_SECRETS="$SECRETS_DIR/booking-infra"

OWNER="${GITHUB_OWNER:-quocnhu}"
TOKEN="${GITHUB_TOKEN:-}"
if [ -s "$INFRA_SECRETS/github_token" ]; then
  TOKEN="$(cat "$INFRA_SECRETS/github_token")"
fi
REPO_URL="${GITHUB_REPO_URL:-}"
REPO="${REPO_URL##*/}"
REPO="${REPO%.git}"
WEBHOOK_TOKEN="${BOOKING_WEBHOOK_TOKEN:-}"
if [ -s "$INFRA_SECRETS/booking_webhook_token" ]; then
  WEBHOOK_TOKEN="$(cat "$INFRA_SECRETS/booking_webhook_token")"
fi
WEBHOOK_URL="https://${APP_DOMAIN}/generic-webhook-trigger/invoke?token=${WEBHOOK_TOKEN}"

if [ -z "$WEBHOOK_TOKEN" ]; then
  echo "$INFRA_SECRETS/booking_webhook_token is empty" >&2
  exit 1
fi

if [ -z "$REPO" ]; then
  echo "GITHUB_REPO_URL is empty in booking-infra/.env" >&2
  exit 1
fi

if [ "$DRY_RUN" = "1" ]; then
  echo "Webhook URL: $WEBHOOK_URL"
  echo "Would configure $OWNER/$REPO -> https://api.github.com/repos/$OWNER/$REPO/hooks"
  exit 0
fi

if [ -z "$TOKEN" ]; then
  cat >&2 <<EOF
GitHub token is empty.

Create a token:
  GitHub -> Settings -> Developer settings -> Personal access tokens
  - classic: scope "admin:repo_hook" (or "repo")
  - fine-grained: repository access + "Webhooks" read/write

Then write it with mode 600:
  printf '%s' '<token>' > "$INFRA_SECRETS/github_token"
  chmod 600 "$INFRA_SECRETS/github_token"

Or export GITHUB_TOKEN=... for a single run:
  ./scripts/create-github-webhook.sh
EOF
  exit 1
fi

api() {
  curl -fsS \
    -H "Authorization: Bearer $TOKEN" \
    -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" \
    "$@"
}

make_payload() {
  local method="$1"
  METHOD="$method" HOOK_URL="$WEBHOOK_URL" python3 - <<'PY'
import json
import os

payload = {
    "active": True,
    "events": ["push"],
    "config": {
        "url": os.environ["HOOK_URL"],
        "content_type": "json",
        "insecure_ssl": "0",
    },
}
if os.environ.get("METHOD") == "POST":
    payload["name"] = "web"
print(json.dumps(payload))
PY
}

hooks_file="$(mktemp)"
trap 'rm -f "$hooks_file"' EXIT

api "https://api.github.com/repos/$OWNER/$REPO/hooks" > "$hooks_file"

existing_id="$(HOOK_URL="$WEBHOOK_URL" python3 - "$hooks_file" <<'PY'
import json
import os
import sys

hooks = json.load(open(sys.argv[1]))
url = os.environ["HOOK_URL"]
for hook in hooks:
    if hook.get("config", {}).get("url") == url:
        print(hook["id"])
        break
PY
)"

if [ -n "$existing_id" ]; then
  payload="$(make_payload PATCH)"
  api -X PATCH \
    -H "Content-Type: application/json" \
    --data-binary "$payload" \
    "https://api.github.com/repos/$OWNER/$REPO/hooks/$existing_id" >/dev/null
  echo "updated webhook on $OWNER/$REPO (id $existing_id)"
else
  payload="$(make_payload POST)"
  api -X POST \
    -H "Content-Type: application/json" \
    --data-binary "$payload" \
    "https://api.github.com/repos/$OWNER/$REPO/hooks" >/dev/null
  echo "created webhook on $OWNER/$REPO"
fi

echo "Done. Push to main on $OWNER/$REPO to trigger booking-app-ci and booking-infra-ci."
