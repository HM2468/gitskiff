#!/usr/bin/env bash
# file: entrypoint.sh (mcp image)
# Renders config/mcp.yml (unless mounted) and runs gitskiff-mcp.
set -Eeu -o pipefail

# Secrets left empty in compose.override.yml come from the files the
# init-secrets service generated (docker/secrets/init.sh)
secret() { [ -n "${!1:-}" ] || [ ! -r "/run/gitskiff/secrets/$2" ] || export "$1=$(< "/run/gitskiff/secrets/$2")"; }
secret GITSKIFF_INTERNAL_TOKEN internal_token

: "${GITSKIFF_URL:?public URL of the app, e.g. https://gitskiff.com}"
: "${GITSKIFF_RAILS_URL:?Rails base URL, e.g. http://rails:3000}"
: "${GITSKIFF_INTERNAL_TOKEN:?shared internal-API secret}"
: "${MCP_REDIS_ADDRESS:?host:port of Redis, e.g. redis:6379}"

cd /opt/gitskiff/mcp
[ -f config/mcp.yml ] || envsubst \
  '$GITSKIFF_URL $GITSKIFF_RAILS_URL $GITSKIFF_INTERNAL_TOKEN $MCP_REDIS_ADDRESS' \
  < templates/mcp.yml.tmpl > config/mcp.yml

exec /opt/gitskiff/mcp/bin/gitskiff-mcp
