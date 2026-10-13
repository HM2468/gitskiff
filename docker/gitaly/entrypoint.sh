#!/usr/bin/env bash
# file: entrypoint.sh (gitaly image)
# Renders gitaly.toml and the git-hook configs (unless mounted) and runs
# gitaly in the foreground.
set -Eeu -o pipefail

# Secrets left empty in compose.override.yml come from the files the
# init-secrets service generated (docker/secrets/init.sh)
secret() { [ -n "${!1:-}" ] || [ ! -r "/run/gitskiff/secrets/$2" ] || export "$1=$(< "/run/gitskiff/secrets/$2")"; }
secret GITSKIFF_INTERNAL_TOKEN internal_token

: "${GITALY_STORAGE_NAME:?must equal the hostname of this container (git-gate dials <storage-name>:9999)}"
: "${GITSKIFF_RAILS_URL:?Rails base URL for the internal API, e.g. http://rails:3000}"
: "${GITSKIFF_INTERNAL_TOKEN:?shared internal-API secret}"
: "${SIDEKIQ_REDIS_ADDRESS:?host:port of the Sidekiq Redis, e.g. redis:6379}"
export SIDEKIQ_REDIS_PASSWORD="${SIDEKIQ_REDIS_PASSWORD:-}"

# Explicit variable list: the APPDIR placeholders must survive for the hook
# binaries to expand at runtime
for hook in pre-receive update post-receive; do
  conf="$GITSKIFF_HOOK_DIR/config/$hook.yml"
  [ -f "$conf" ] || envsubst \
    '$GITSKIFF_RAILS_URL $GITSKIFF_INTERNAL_TOKEN $SIDEKIQ_REDIS_ADDRESS $SIDEKIQ_REDIS_PASSWORD' \
    < "$GITSKIFF_HOOK_DIR/templates/$hook.yml.tmpl" > "$conf"
done

mkdir -p "$GITSKIFF_HOOK_DIR/logs"
envsubst < /opt/gitskiff/gitaly/gitaly.toml.tmpl > /opt/gitskiff/gitaly/gitaly.toml
exec /opt/gitskiff/gitaly/bin/gitaly /opt/gitskiff/gitaly/gitaly.toml
