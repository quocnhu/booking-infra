#!/bin/sh
set -eu

if [ -f /run/secrets/jenkins_admin_password ]; then
  JENKINS_ADMIN_PASSWORD="$(cat /run/secrets/jenkins_admin_password)"
  export JENKINS_ADMIN_PASSWORD
fi

if [ -f /run/secrets/booking_webhook_token ]; then
  BOOKING_WEBHOOK_TOKEN="$(cat /run/secrets/booking_webhook_token)"
  export BOOKING_WEBHOOK_TOKEN
fi

if [ -s /run/secrets/dockerhub_token ]; then
  DOCKERHUB_TOKEN="$(cat /run/secrets/dockerhub_token)"
  export DOCKERHUB_TOKEN
fi

exec /usr/bin/tini -- /usr/local/bin/jenkins.sh
