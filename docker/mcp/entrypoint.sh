#!/usr/bin/env bash
# file: entrypoint.sh (mcp image)
# Renders config/mcp.yml (unless mounted) and runs gitskiff-mcp.
set -Eeu -o pipefail

# Unset secrets come from the files the init-secrets service generated
# (docker/secrets/init.sh); compose passes none of them
secret() { [ -n "${!1:-}" ] || [ ! -r "/run/gitskiff/secrets/$2" ] || export "$1=$(< "/run/gitskiff/secrets/$2")"; }
secret GITSKIFF_INTERNAL_TOKEN internal_token

export GITSKIFF_URL="${GITSKIFF_PROTOCOL:-http}://${GITSKIFF_HOST:?public host of the app, e.g. gitskiff.com}"
: "${GITSKIFF_RAILS_URL:?Rails base URL, e.g. http://rails:3000}"
: "${GITSKIFF_INTERNAL_TOKEN:?shared internal-API secret}"
export MCP_REDIS_ADDRESS="${REDIS_HOST:?host of Redis, e.g. redis}:${REDIS_PORT:-6379}"
export REDIS_PASSWORD="${REDIS_PASSWORD:-}"

cd /opt/gitskiff/mcp
[ -f config/mcp.yml ] || envsubst \
  '$GITSKIFF_URL $GITSKIFF_RAILS_URL $GITSKIFF_INTERNAL_TOKEN $MCP_REDIS_ADDRESS $REDIS_PASSWORD' \
  < templates/mcp.yml.tmpl > config/mcp.yml

exec /opt/gitskiff/mcp/bin/gitskiff-mcp
