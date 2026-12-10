#!/usr/bin/env bash
set -euo pipefail

SERVICE="${1:-all}"
: "${DOCKERHUB_USER:?DOCKERHUB_USER is required}"

KEEP="${KEEP_IMAGE_VERSIONS:-3}"
BACKEND_REPO="${DOCKERHUB_BACKEND_REPO:-booking-backend}"
FRONTEND_REPO="${DOCKERHUB_FRONTEND_REPO:-booking-frontend}"

case "$SERVICE" in
  backend) REPOS=("$BACKEND_REPO") ;;
  frontend) REPOS=("$FRONTEND_REPO") ;;
  all) REPOS=("$BACKEND_REPO" "$FRONTEND_REPO") ;;
  *)
    echo "Usage: $0 backend|frontend|all" >&2
    exit 1
    ;;
esac

prune_local() {
  local repo="$1"
  local tags=()

  mapfile -t tags < <(
    docker image ls "$DOCKERHUB_USER/$repo" --format '{{.Tag}}' 2>/dev/null \
      | grep -E '^build-[0-9]+$' \
      | sort -t- -k2 -nr || true
  )

  if [ "${#tags[@]}" -le "$KEEP" ]; then
    echo "local $repo: ${#tags[@]} build tag(s), nothing to prune"
    return
  fi

  local tag
  for tag in "${tags[@]:$KEEP}"; do
    echo "local: removing $DOCKERHUB_USER/$repo:$tag"
    docker rmi "$DOCKERHUB_USER/$repo:$tag" >/dev/null 2>&1 \
      || echo "local: $repo:$tag is still in use or already gone"
  done
}

for repo in "${REPOS[@]}"; do
  prune_local "$repo"
done

if ! command -v jq >/dev/null 2>&1; then
  echo "jq is required for Docker Hub retention; skipping." >&2
  exit 0
fi

DOCKERHUB_PASSWORD="${DOCKERHUB_TOKEN:-}"
if [ -z "$DOCKERHUB_PASSWORD" ]; then
  echo "DOCKERHUB_TOKEN is not available (Jenkins credential dockerhub-token); skipping Docker Hub tag retention."
  exit 0
fi

TOKEN="$(
  curl -fsS -H 'Content-Type: application/json' \
    -d "{\"username\":\"$DOCKERHUB_USER\",\"password\":\"$DOCKERHUB_PASSWORD\"}" \
    https://hub.docker.com/v2/users/login \
    | jq -r '.token // empty' || true
)"

if [ -z "$TOKEN" ]; then
  echo "Docker Hub login failed; check DOCKERHUB_TOKEN. Skipping remote retention." >&2
  exit 0
fi

for repo in "${REPOS[@]}"; do
  echo "Docker Hub: pruning $DOCKERHUB_USER/$repo to the newest $KEEP build tags"
  page=1
  tags_file="$(mktemp)"

  while :; do
    resp="$(
      curl -fsS -H "Authorization: JWT $TOKEN" \
        "https://hub.docker.com/v2/repositories/$DOCKERHUB_USER/$repo/tags/?page_size=100&page=$page" \
        2>/dev/null || true
    )"
    [ -z "$resp" ] && break

    echo "$resp" | jq -r '.results[]?.name' >> "$tags_file"
    next="$(echo "$resp" | jq -r '.next // empty')"
    [ -z "$next" ] && break
    page=$((page + 1))
  done

  mapfile -t tags < <(
    grep -E '^build-[0-9]+$' "$tags_file" | sort -t- -k2 -nr || true
  )
  rm -f "$tags_file"

  if [ "${#tags[@]}" -le "$KEEP" ]; then
    echo "  ${#tags[@]} build tag(s), nothing to delete"
    continue
  fi

  for tag in "${tags[@]:$KEEP}"; do
    echo "  deleting $repo:$tag"
    curl -fsS -X DELETE -H "Authorization: JWT $TOKEN" \
      "https://hub.docker.com/v2/repositories/$DOCKERHUB_USER/$repo/tags/$tag/" >/dev/null \
      || echo "  could not delete $repo:$tag (continuing)"
  done
done
