#!/usr/bin/env bash
# file: entrypoint.sh (gitaly image)
# Renders gitaly.toml and the git-hook configs (unless mounted) and runs
# gitaly in the foreground.
set -Eeu -o pipefail

# Unset secrets come from the files the init-secrets service generated
# (docker/secrets/init.sh); compose passes none of them
secret() { [ -n "${!1:-}" ] || [ ! -r "/run/gitskiff/secrets/$2" ] || export "$1=$(< "/run/gitskiff/secrets/$2")"; }
secret GITSKIFF_INTERNAL_TOKEN internal_token

: "${GITALY_STORAGE_NAME:?must equal the hostname of this container (git-gate dials <storage-name>:9999)}"
: "${GITSKIFF_RAILS_URL:?Rails base URL for the internal API, e.g. http://rails:3000}"
: "${GITSKIFF_INTERNAL_TOKEN:?shared internal-API secret}"
# Explicit variable list: the APPDIR placeholders must survive for the hook
# binaries to expand at runtime
for hook in pre-receive update; do
  conf="$GITSKIFF_HOOK_DIR/config/$hook.yml"
  [ -f "$conf" ] || envsubst \
    '$GITSKIFF_RAILS_URL $GITSKIFF_INTERNAL_TOKEN' \
    < "$GITSKIFF_HOOK_DIR/templates/$hook.yml.tmpl" > "$conf"
done

mkdir -p "$GITSKIFF_HOOK_DIR/logs"
envsubst < /opt/gitskiff/gitaly/gitaly.toml.tmpl > /opt/gitskiff/gitaly/gitaly.toml
exec /opt/gitskiff/gitaly/bin/gitaly /opt/gitskiff/gitaly/gitaly.toml
