#!/usr/bin/env bash
# Shared Docker resources used by both the application and booking-infra
# stacks. Safe to run on every pipeline build.
set -euo pipefail

if docker network inspect booking_net >/dev/null 2>&1; then
  echo "Network booking_net already exists"
else
  docker network create booking_net >/dev/null
  echo "Created network booking_net"
fi

if docker volume inspect booking_uploads >/dev/null 2>&1; then
  echo "Volume booking_uploads already exists"
else
  docker volume create booking_uploads >/dev/null
  echo "Created volume booking_uploads"
fi
