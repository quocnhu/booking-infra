#!/bin/sh
set -eu

APP_DOMAIN="${APP_DOMAIN:?APP_DOMAIN is required}"
WWW_DOMAIN="${WWW_DOMAIN:-www.$APP_DOMAIN}"

export APP_DOMAIN
export WWW_DOMAIN

LIVE="/etc/letsencrypt/live/$APP_DOMAIN"
SSL="/etc/nginx/ssl"

mkdir -p "$SSL"

if ! command -v envsubst >/dev/null 2>&1; then
  echo "nginx: envsubst is required to render default.conf" >&2
  exit 1
fi

envsubst '${APP_DOMAIN} ${WWW_DOMAIN}' \
  < /etc/nginx/default.conf.template \
  > /etc/nginx/conf.d/default.conf

if ! command -v openssl >/dev/null 2>&1; then
  apk add --no-cache openssl >/dev/null 2>&1 || true
fi

copy_live_cert() {
  if [ -f "$LIVE/fullchain.pem" ] && [ -f "$LIVE/privkey.pem" ]; then
    cp "$LIVE/fullchain.pem" "$SSL/fullchain.pem"
    cp "$LIVE/privkey.pem" "$SSL/privkey.pem"
    echo "nginx: using Let's Encrypt certificate from $LIVE"
    return 0
  fi
  return 1
}

make_self_signed() {
  SAN="DNS:$APP_DOMAIN,DNS:$WWW_DOMAIN,IP:127.0.0.1"

  openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
    -subj "/CN=$APP_DOMAIN" \
    -addext "subjectAltName=$SAN" \
    -keyout "$SSL/privkey.pem" \
    -out "$SSL/fullchain.pem" >/dev/null 2>&1

  echo "nginx: created self-signed certificate ($SAN)"
}

if ! copy_live_cert; then
  make_self_signed
fi

# certbot writes to the shared volume; copy the renewed certificate into the
# nginx container and reload without restarting it.
(
  LAST=""
  while :; do
    sleep 30
    if [ -f "$LIVE/fullchain.pem" ] && [ -f "$LIVE/privkey.pem" ]; then
      NEW="$(sha256sum "$LIVE/fullchain.pem" | awk '{print $1}')"
      if [ "$NEW" != "$LAST" ]; then
        cp "$LIVE/fullchain.pem" "$SSL/fullchain.pem"
        cp "$LIVE/privkey.pem" "$SSL/privkey.pem"
        nginx -t >/dev/null 2>&1 && nginx -s reload || true
        LAST="$NEW"
      fi
    fi
  done
) &

exec nginx -g 'daemon off;'
