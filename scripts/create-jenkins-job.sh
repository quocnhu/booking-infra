#!/usr/bin/env bash
set -euo pipefail
umask 077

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

: "${GITHUB_REPO_URL:?GITHUB_REPO_URL is required}"

SECRETS_DIR="${BOOKING_SECRETS_DIR:?BOOKING_SECRETS_DIR is required (outside the repository)}"
JENKINS_ADMIN_PASSWORD_FILE="$SECRETS_DIR/booking-infra/jenkins_admin_password"
JENKINS_ADMIN_PASSWORD="${JENKINS_ADMIN_PASSWORD:-}"
if [ -s "$JENKINS_ADMIN_PASSWORD_FILE" ]; then
  JENKINS_ADMIN_PASSWORD="$(cat "$JENKINS_ADMIN_PASSWORD_FILE")"
fi
: "${JENKINS_ADMIN_PASSWORD:?jenkins admin password is missing ($JENKINS_ADMIN_PASSWORD_FILE)}"

JENKINS_ADMIN_ID="${JENKINS_ADMIN_ID:-admin}"
GITHUB_CREDENTIALS_ID="${GITHUB_CREDENTIALS_ID:-}"

JOB_NAMES=("booking-app-ci" "booking-infra-ci")
JOB_FILES=("application/Jenkinsfile" "booking-infra/Jenkinsfile")
JOB_DESCRIPTIONS=(
  "Test, build and deploy frontend + backend (application/Jenkinsfile)"
  "Validate, build and deploy infrastructure (booking-infra/Jenkinsfile)"
)

for JOB_FILE in "${JOB_FILES[@]}"; do
  if [ ! -f "$ROOT/../$JOB_FILE" ]; then
    echo "Jenkinsfile not found at $ROOT/../$JOB_FILE" >&2
    exit 1
  fi
done

for i in "${!JOB_NAMES[@]}"; do
  JOB_NAME="${JOB_NAMES[$i]}"
  JOB_FILE="${JOB_FILES[$i]}"
  JOB_DESCRIPTION="${JOB_DESCRIPTIONS[$i]}"
  JOB_XML="/tmp/${JOB_NAME}.xml"

  python3 - "$JOB_XML" "$GITHUB_REPO_URL" "$GITHUB_CREDENTIALS_ID" "$JOB_NAME" "$JOB_FILE" "$JOB_DESCRIPTION" <<'PY'
import sys
from pathlib import Path
from xml.sax.saxutils import escape

job_xml = Path(sys.argv[1])
repo_url = escape(sys.argv[2])
credentials_id = escape(sys.argv[3]) if sys.argv[3] else ""
job_name = escape(sys.argv[4])
script_path = escape(sys.argv[5])
description = escape(sys.argv[6])

credentials = (
    f"          <credentialsId>{credentials_id}</credentialsId>\n"
    if credentials_id
    else ""
)

xml = f'''<?xml version='1.1' encoding='UTF-8'?>
<flow-definition plugin="workflow-job">
  <description>{description}</description>
  <keepDependencies>false</keepDependencies>
  <properties/>
  <definition class="org.jenkinsci.plugins.workflow.cps.CpsScmFlowDefinition" plugin="workflow-cps">
    <scm class="hudson.plugins.git.GitSCM" plugin="git">
      <configVersion>2</configVersion>
      <userRemoteConfigs>
        <hudson.plugins.git.UserRemoteConfig>
          <url>{repo_url}</url>
{credentials}        </hudson.plugins.git.UserRemoteConfig>
      </userRemoteConfigs>
      <branches>
        <hudson.plugins.git.BranchSpec>
          <name>*/main</name>
        </hudson.plugins.git.BranchSpec>
      </branches>
      <doGenerateSubmoduleConfigurations>false</doGenerateSubmoduleConfigurations>
      <submoduleCfg class="empty-list"/>
      <extensions/>
    </scm>
    <scriptPath>{script_path}</scriptPath>
    <lightweight>true</lightweight>
  </definition>
  <triggers/>
  <disabled>false</disabled>
</flow-definition>
'''
job_xml.write_text(xml)
print(f"wrote {job_xml} for {job_name}")
PY
done

for _ in $(seq 1 60); do
  if docker compose -f jenkins-compose.yaml exec -T jenkins curl -fsS http://127.0.0.1:8080/login >/dev/null 2>&1; then
    break
  fi
  sleep 5
done

docker compose -f jenkins-compose.yaml exec -T \
  -e JENKINS_ADMIN_ID="$JENKINS_ADMIN_ID" \
  -e JENKINS_ADMIN_PASSWORD="$JENKINS_ADMIN_PASSWORD" \
  jenkins sh -c '
    set -eu
    [ -f /tmp/jenkins-cli.jar ] || curl -fsS http://127.0.0.1:8080/jnlpJars/jenkins-cli.jar -o /tmp/jenkins-cli.jar
    printf "%s\n" "$JENKINS_ADMIN_ID:$JENKINS_ADMIN_PASSWORD" > /tmp/jenkins-cli-auth
    chmod 600 /tmp/jenkins-cli-auth
  '

for OLD_JOB in booking-ci booking-backend-ci booking-frontend-ci; do
  if docker compose -f jenkins-compose.yaml exec -T -e OLD_JOB="$OLD_JOB" jenkins sh -c '
    java -jar /tmp/jenkins-cli.jar -s http://127.0.0.1:8080/ \
      -auth @/tmp/jenkins-cli-auth -http get-job "$OLD_JOB" >/dev/null 2>&1
  '; then
    docker compose -f jenkins-compose.yaml exec -T -e OLD_JOB="$OLD_JOB" jenkins sh -c '
      java -jar /tmp/jenkins-cli.jar -s http://127.0.0.1:8080/ \
        -auth @/tmp/jenkins-cli-auth -http delete-job "$OLD_JOB"
    '
    echo "Removed old job '$OLD_JOB'."
  fi
done

for i in "${!JOB_NAMES[@]}"; do
  JOB_NAME="${JOB_NAMES[$i]}"
  JOB_XML="/tmp/${JOB_NAME}.xml"

  if docker compose -f jenkins-compose.yaml exec -T -e JOB_NAME="$JOB_NAME" jenkins sh -c '
    java -jar /tmp/jenkins-cli.jar -s http://127.0.0.1:8080/ \
      -auth @/tmp/jenkins-cli-auth -http get-job "$JOB_NAME" >/dev/null 2>&1
  '; then
    ACTION="update-job"
  else
    ACTION="create-job"
  fi

  docker compose -f jenkins-compose.yaml exec -T -e JOB_NAME="$JOB_NAME" jenkins sh -c "
    java -jar /tmp/jenkins-cli.jar -s http://127.0.0.1:8080/ \
      -auth @/tmp/jenkins-cli-auth -http $ACTION \"\$JOB_NAME\"
  " < "$JOB_XML"

  rm -f "$JOB_XML"
  echo "Jenkins job '$JOB_NAME' is ready."
done

echo
echo "Jobs: ${JOB_NAMES[*]}"
echo "Run both once to activate the webhook trigger:"
echo "  ./scripts/trigger-jenkins.sh"
echo
echo "GitHub webhook URL:"
echo "  https://${APP_DOMAIN:-quocnhu.online}/generic-webhook-trigger/invoke?token=<BOOKING_WEBHOOK_TOKEN>"
echo "Repository:"
echo "  ${GITHUB_REPO_URL}"
echo
echo "Jenkins URL: ${JENKINS_BASE_URL:-http://127.0.0.1:8082/}"
