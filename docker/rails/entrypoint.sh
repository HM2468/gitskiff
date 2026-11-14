#!/usr/bin/env bash
# file: entrypoint.sh

# -e exit on any error; -E preserve ERR trap; pipefail bubble up pipe failures
# -u is intentionally omitted to avoid crashing on unset variables
set -Ee -o pipefail

### ---- feature toggles (all overridable via env) ----
# gitaly, git-gate, lfsd and mcp run in their own containers (compose.yml);
# this container runs Puma and, unless disabled, Sidekiq.
START_SIDEKIQ="${START_SIDEKIQ:-true}"

RAILS_ENV="${RAILS_ENV:-production}"
DB_HOST="${DB_HOST:-postgres18}"
DB_PORT="${DB_PORT:-5432}"
REDIS_HOST="${REDIS_HOST:-redis}"
REDIS_PORT="${REDIS_PORT:-6379}"

# Low default to save memory; compose.yml sets the real value (docker/config.yml)
SIDEKIQ_CONCURRENCY="${SIDEKIQ_CONCURRENCY:-2}"

# Simple TCP readiness probe for dependency services
wait_for_tcp () {
  local host="$1"
  local port="$2"
  local label="$3"
  echo "[entrypoint] waiting for $label ($host:$port)..."
  while ! (echo > /dev/tcp/"$host"/"$port") 2>/dev/null; do
    sleep 1
  done
  echo "[entrypoint] $label is ready."
}

# ---------------------------------------
# Track background PIDs for graceful shutdown
# ---------------------------------------
PIDS=()

start_bg () {
  "$@" &
  PIDS+=($!)
}

cleanup() {
  echo "[entrypoint] caught stop signal, shutting down children..."
  for pid in "${PIDS[@]:-}"; do
    kill -TERM "$pid" 2>/dev/null || true
  done
  wait || true
}
trap cleanup SIGINT SIGTERM

echo "[entrypoint] ===== boot sequence start ====="

cd /home/git/gitskiff

# 1. Wait for dependencies: PostgreSQL / Redis
wait_for_tcp "$DB_HOST" "$DB_PORT" "postgres"
wait_for_tcp "$REDIS_HOST" "$REDIS_PORT" "redis"

# 2. Run database migrations (idempotent; safe to run on every startup)
echo "[entrypoint] running db:migrate..."
bundle exec rails db:migrate

# 3. Start Sidekiq in background, after the migrations so jobs see the current schema. Queue list comes from config/sidekiq.yml
# (the single source of truth) — do not duplicate queue names here.
if [ "$START_SIDEKIQ" = "true" ]; then
  echo "[entrypoint] starting sidekiq (concurrency=$SIDEKIQ_CONCURRENCY)..."

  start_bg bundle exec sidekiq -e "$RAILS_ENV" -c "$SIDEKIQ_CONCURRENCY" -C config/sidekiq.yml
else
  echo "[entrypoint] START_SIDEKIQ=false -> skip sidekiq"
fi

# 4. Publish the image's precompiled assets to nginx: the assets_public
# volume (mounted at ASSETS_EXPORT_DIR, read-only in the gateway) gets this
# image's files on every start, so a new image needs no volume reset. Files
# are fingerprinted: older ones stay, for pages still open in browsers.
ASSETS_EXPORT_DIR="${ASSETS_EXPORT_DIR:-/home/git/public-assets}"
if [ -d "$ASSETS_EXPORT_DIR" ] && [ -w "$ASSETS_EXPORT_DIR" ]; then
  echo "[entrypoint] publishing assets to $ASSETS_EXPORT_DIR..."
  cp -a public/assets/. "$ASSETS_EXPORT_DIR"/
fi

# 5. Start Puma in the foreground as PID 1
echo "[entrypoint] starting puma..."
exec bundle exec puma -C /home/git/puma.rb
