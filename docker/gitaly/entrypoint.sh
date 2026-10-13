#!/usr/bin/env bash
# file: entrypoint.sh (gitaly image)
# Renders gitaly.toml from the template and runs gitaly in the foreground.
set -Eeu -o pipefail

: "${GITALY_STORAGE_NAME:?must equal the hostname of this container (git-gate dials <storage-name>:9999)}"
: "${GITSKIFF_RAILS_URL:?Rails base URL for the internal API, e.g. http://rails:3000}"
: "${GITSKIFF_INTERNAL_TOKEN:?shared internal-API secret}"
export GITALY_AUTH_TOKEN="${GITALY_AUTH_TOKEN:-}"
[ -n "$GITALY_AUTH_TOKEN" ] || echo "[entrypoint][WARN] GITALY_AUTH_TOKEN is empty: gRPC is unauthenticated"

# git-hook reads <hook>.yml from its config dir; mount it with real values
for hook in pre-receive update post-receive; do
  [ -f "$GITSKIFF_HOOK_DIR/config/$hook.yml" ] || \
    echo "[entrypoint][WARN] $GITSKIFF_HOOK_DIR/config/$hook.yml missing; pushes will fail"
done

mkdir -p "$GITSKIFF_HOOK_DIR/logs"
envsubst < /opt/gitskiff/gitaly/gitaly.toml.tmpl > /opt/gitskiff/gitaly/gitaly.toml
exec /opt/gitskiff/gitaly/bin/gitaly /opt/gitskiff/gitaly/gitaly.toml
