#!/usr/bin/env bash
# file: entrypoint.sh (lfsd image)
# Renders lfsd.ini (unless mounted at LFSD_CONFIG_PATH) and runs lfsd.
set -Eeu -o pipefail

# Secrets left empty in compose.override.yml come from the files the
# init-secrets service generated (docker/secrets/init.sh)
secret() { [ -n "${!1:-}" ] || [ ! -r "/run/gitskiff/secrets/$2" ] || export "$1=$(< "/run/gitskiff/secrets/$2")"; }
secret GITSKIFF_INTERNAL_TOKEN internal_token

if [ ! -f "$LFSD_CONFIG_PATH" ]; then
  for var in GITSKIFF_URL DB_HOST DB_PORT LFS_DB_NAME DB_USERNAME DB_PASSWORD \
             GITSKIFF_RAILS_URL GITSKIFF_INTERNAL_TOKEN REDIS_URL \
             S3_ACCESS_KEY S3_SECRET_KEY S3_PUBLIC_ENDPOINT; do
    [ -n "${!var:-}" ] || { echo "[entrypoint][FATAL] $var is not set"; exit 1; }
  done
  envsubst '$GITSKIFF_URL $DB_HOST $DB_PORT $LFS_DB_NAME $DB_USERNAME $DB_PASSWORD
            $GITSKIFF_RAILS_URL $GITSKIFF_INTERNAL_TOKEN $REDIS_URL
            $S3_ACCESS_KEY $S3_SECRET_KEY $S3_PUBLIC_ENDPOINT' \
    < /opt/gitskiff/lfsd/templates/lfsd.ini.tmpl > "$LFSD_CONFIG_PATH"
fi

exec /opt/gitskiff/lfsd/bin/lfsd
