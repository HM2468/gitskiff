#!/usr/bin/env bash
# file: entrypoint.sh (lfsd image)
# Renders lfsd.ini (unless mounted at LFSD_CONFIG_PATH) and runs lfsd.
set -Eeu -o pipefail

# Unset secrets come from the files the init-secrets service generated
# (docker/secrets/init.sh); compose passes none of them
secret() { [ -n "${!1:-}" ] || [ ! -r "/run/gitskiff/secrets/$2" ] || export "$1=$(< "/run/gitskiff/secrets/$2")"; }
secret GITSKIFF_INTERNAL_TOKEN internal_token

# disable: the bundled postgres14 has no TLS
export DB_SSLMODE="${DB_SSLMODE:-disable}"
export GITSKIFF_URL="${GITSKIFF_PROTOCOL:-http}://${GITSKIFF_HOST:-}"

# Percent-encodes a URL userinfo part (go-redis decodes it)
urlencode() {
  local LC_ALL=C s=$1 out='' c i
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case $c in
      [A-Za-z0-9._~-]) out+=$c ;;
      *) printf -v c '%%%02X' "'$c"; out+=$c ;;
    esac
  done
  printf '%s' "$out"
}
# Redis database 1; Rails uses 0
REDIS_URL="redis://${REDIS_HOST:-}:${REDIS_PORT:-6379}/1"
[ -z "${REDIS_PASSWORD:-}" ] || REDIS_URL="redis://:$(urlencode "$REDIS_PASSWORD")@${REDIS_HOST:-}:${REDIS_PORT:-6379}/1"
export REDIS_URL

if [ ! -f "$LFSD_CONFIG_PATH" ]; then
  for var in GITSKIFF_HOST DB_HOST DB_PORT LFS_DB_NAME DB_USERNAME DB_PASSWORD \
             GITSKIFF_RAILS_URL GITSKIFF_INTERNAL_TOKEN REDIS_HOST \
             S3_ACCESS_KEY S3_SECRET_KEY S3_PUBLIC_ENDPOINT; do
    [ -n "${!var:-}" ] || { echo "[entrypoint][FATAL] $var is not set"; exit 1; }
  done
  envsubst '$GITSKIFF_URL $DB_HOST $DB_PORT $LFS_DB_NAME $DB_USERNAME $DB_PASSWORD $DB_SSLMODE
            $GITSKIFF_RAILS_URL $GITSKIFF_INTERNAL_TOKEN $REDIS_URL
            $S3_ACCESS_KEY $S3_SECRET_KEY $S3_PUBLIC_ENDPOINT' \
    < /opt/gitskiff/lfsd/templates/lfsd.ini.tmpl > "$LFSD_CONFIG_PATH"
fi

exec /opt/gitskiff/lfsd/bin/lfsd
