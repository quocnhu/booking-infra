#!/usr/bin/env bash
set -euo pipefail

# Remove containers from the old single-project deployment (name: booking-app).
# Volumes and networks are intentionally left intact.
mapfile -t IDS < <(
  docker ps -aq \
    --filter label=com.docker.compose.project=booking-app 2>/dev/null || true
)

if [ "${#IDS[@]}" -eq 0 ]; then
  echo "No legacy booking-app containers found."
  exit 0
fi

echo "Removing ${#IDS[@]} legacy booking-app container(s):"
printf '  %s\n' "${IDS[@]}"
docker rm -f "${IDS[@]}"
echo "Legacy app containers removed. Volumes are preserved."
