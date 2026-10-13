#!/usr/bin/env bash
# file: entrypoint.sh (git-gate image)
# Runs http-gate and ssh-gate side by side; when either exits, stop the other
# and exit so the container restart policy brings both back.
set -Eeu -o pipefail

cd /opt/gitskiff/gate
for name in http-gate ssh-gate; do
  [ -f "config/$name.yml" ] || { echo "[entrypoint][FATAL] config/$name.yml missing"; exit 1; }
done

./http-gate & http_pid=$!
./ssh-gate & ssh_pid=$!
trap 'kill -TERM "$http_pid" "$ssh_pid" 2>/dev/null || true' SIGINT SIGTERM

status=0
wait -n "$http_pid" "$ssh_pid" || status=$?
kill -TERM "$http_pid" "$ssh_pid" 2>/dev/null || true
wait || true
exit "$status"
