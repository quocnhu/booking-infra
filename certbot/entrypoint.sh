#!/bin/sh
set -eu

APP_DOMAIN="${APP_DOMAIN:?APP_DOMAIN is required}"
WWW_DOMAIN="${WWW_DOMAIN:-www.$APP_DOMAIN}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:?CERTBOT_EMAIL is required}"

WEBROOT="/var/www/certbot"
LIVE="/etc/letsencrypt/live/$APP_DOMAIN"

mkdir -p "$WEBROOT/.well-known/acme-challenge"

issue_certificate() {
  certbot certonly \
    --webroot -w "$WEBROOT" \
    --cert-name "$APP_DOMAIN" \
    -d "$APP_DOMAIN" \
    -d "$WWW_DOMAIN" \
    --email "$CERTBOT_EMAIL" \
    --agree-tos \
    --no-eff-email \
    --non-interactive
}

if [ ! -f "$LIVE/fullchain.pem" ]; then
  until issue_certificate; do
    echo "certbot: initial issuance failed; retrying in 5 minutes" >&2
    sleep 300
  done
fi

trap 'exit 0' TERM INT

while :; do
  sleep 43200 &
  wait $!
  certbot renew --webroot -w "$WEBROOT" --quiet || true
done
