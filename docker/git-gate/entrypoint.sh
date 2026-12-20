#!/usr/bin/env bash
# file: entrypoint.sh (git-gate image)
# Renders the gate configs (unless mounted), creates the SSH host key on first
# start, then runs http-gate and ssh-gate side by side; when either exits,
# stop the other and exit so the container restart policy brings both back.
set -Eeu -o pipefail

# Unset secrets come from the files the init-secrets service generated
# (docker/secrets/init.sh); compose passes none of them
secret() { [ -n "${!1:-}" ] || [ ! -r "/run/gitskiff/secrets/$2" ] || export "$1=$(< "/run/gitskiff/secrets/$2")"; }
secret GITSKIFF_INTERNAL_TOKEN internal_token
secret SSH_GATE_STATUS_TOKEN ssh_gate_status_token

: "${GITSKIFF_RAILS_URL:?Rails base URL for the internal API, e.g. http://rails:3000}"
: "${GITSKIFF_INTERNAL_TOKEN:?shared internal-API secret}"
export GITSKIFF_URL="${GITSKIFF_PROTOCOL:-http}://${GITSKIFF_HOST:?public host of the app, e.g. gitskiff.com}"
export SSH_GATE_STATUS_TOKEN="${SSH_GATE_STATUS_TOKEN:-$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')}"
# Absolute path Rails prefixes to every repository path, which the gates strip
# before calling gitaly: the gitaly storage path unless the repositories live
# elsewhere (bin/dev mounts the host directory at its own path)
export GITSKIFF_REPO_PREFIX="${GITSKIFF_REPO_PREFIX:-/home/git/repositories/}"

cd /opt/gitskiff/gate
for name in http-gate ssh-gate; do
  if [ ! -f "config/$name.yml" ]; then
    envsubst '$GITSKIFF_RAILS_URL $GITSKIFF_INTERNAL_TOKEN $GITSKIFF_URL $SSH_GATE_STATUS_TOKEN $GITSKIFF_REPO_PREFIX' \
      < "templates/$name.yml.tmpl" > "config/$name.yml"
  fi
done

if [ ! -f keys/ssh_host_ed25519_key ]; then
  echo "[entrypoint] generating SSH host key keys/ssh_host_ed25519_key"
  ssh-keygen -q -t ed25519 -N '' -C gitskiff -f keys/ssh_host_ed25519_key
fi

./http-gate --stdlog & http_pid=$!
./ssh-gate --stdlog & ssh_pid=$!
trap 'kill -TERM "$http_pid" "$ssh_pid" 2>/dev/null || true' SIGINT SIGTERM

status=0
wait -n "$http_pid" "$ssh_pid" || status=$?
kill -TERM "$http_pid" "$ssh_pid" 2>/dev/null || true
wait || true
exit "$status"
