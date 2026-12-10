FROM nginx:1.27-alpine

# bootstrap.sh generates the self-signed fallback certificate before the
# Let's Encrypt certificate exists, so openssl must be available at startup.
RUN apk add --no-cache openssl
