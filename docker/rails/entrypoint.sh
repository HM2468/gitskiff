#!/usr/bin/env bash
# file: entrypoint.sh

# -e exit on any error; -E preserve ERR trap; pipefail bubble up pipe failures
# -u is intentionally omitted to avoid crashing on unset variables
set -Ee -o pipefail

### ---- feature toggles (all overridable via env) ----
START_GITALY="${START_GITALY:-true}"
START_GITGATE="${START_GITGATE:-true}"
START_SIDEKIQ="${START_SIDEKIQ:-true}"

RAILS_ENV="${RAILS_ENV:-production}"
REDIS_URL="${REDIS_URL:-redis://redis:6379/0}"
PG_HOST="${PG_HOST:-postgres14}"
PG_PORT="${PG_PORT:-5432}"
REDIS_HOST="${REDIS_HOST:-redis}"
REDIS_PORT="${REDIS_PORT:-6379}"

# Keep concurrency low by default to reduce memory usage in local dev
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

# 0. Verify source code is mounted
if [ ! -f /home/git/gitskiff/config/puma.rb ]; then
  echo "[entrypoint][FATAL] config/puma.rb not found — is the source directory mounted?"
  exit 1
fi

cd /home/git/gitskiff

# 1. Wait for dependencies: PostgreSQL / Redis
wait_for_tcp "$PG_HOST" "$PG_PORT" "postgres14"
wait_for_tcp "$REDIS_HOST" "$REDIS_PORT" "redis"

# 2. Start gitaly / gate (Go binaries) if enabled
if [ "$START_GITALY" = "true" ]; then
  if [ -x /run/golang/gitaly-bin/gitaly ] && [ -f /run/golang/gitaly.toml.tmpl ]; then
    echo "[entrypoint] generating gitaly.toml from template..."
    # Rails runs in the same container, so the internal API is on localhost.
    export GITSKIFF_RAILS_URL="${GITSKIFF_RAILS_URL:-http://localhost:3000}"
    # pushguard install prefix with the <hook>.d/ symlink layout (make install hookd)
    export GITSKIFF_HOOK_DIR="${GITSKIFF_HOOK_DIR:-/run/golang/git-hook}"
    envsubst < /run/golang/gitaly.toml.tmpl > /run/golang/gitaly.toml
    echo "[entrypoint] starting gitaly..."
    /run/golang/gitaly-bin/gitaly /run/golang/gitaly.toml \
      >>/run/golang/logs/gitaly.out 2>>/run/golang/logs/gitaly.err &
    PIDS+=($!)
  else
    echo "[entrypoint] skip gitaly (binary or config template missing)"
  fi
else
  echo "[entrypoint] START_GITALY=false -> skip gitaly"
fi

if [ "$START_GITGATE" = "true" ]; then
  if [ -x /run/golang/gate/http-gate ]; then
    echo "[entrypoint] starting http-gate..."
    start_bg /run/golang/gate/http-gate
  else
    echo "[entrypoint] skip http-gate (not found)"
  fi

  if [ -x /run/golang/gate/ssh-gate ]; then
    echo "[entrypoint] starting ssh-gate..."
    start_bg /run/golang/gate/ssh-gate
  else
    echo "[entrypoint] skip ssh-gate (not found)"
  fi
else
  echo "[entrypoint] START_GITGATE=false -> skip gates"
fi

# 3. Start Sidekiq in background, covering all queues
if [ "$START_SIDEKIQ" = "true" ]; then
  echo "[entrypoint] starting sidekiq (concurrency=$SIDEKIQ_CONCURRENCY)..."

  QUEUES=(
    repo
    common
    remove_repo
    notification
    http_request
    doc_file
    post_receive
    pull_request
    note
    create_pull_request
    update_pull_requests
    slow_update_pull_requests
    contribution_statistic
    mailer
    default
    webhook
    http_request_webhook
    repo_contributors
    invalid_gpg_signature_update
    create_gpg_signature
    doc_version
    file_export
    doc_backup
    migrate_issues
    issue_state_migrate
    doc_export
    git_api
    branch
    event
  )

  SIDEKIQ_ARGS=(-e "$RAILS_ENV" -c "$SIDEKIQ_CONCURRENCY")
  for q in "${QUEUES[@]}"; do
    SIDEKIQ_ARGS+=(-q "$q")
  done

  start_bg bundle exec sidekiq "${SIDEKIQ_ARGS[@]}"
else
  echo "[entrypoint] START_SIDEKIQ=false -> skip sidekiq"
fi

# 4. Run database migrations (idempotent; safe to run on every startup)
echo "[entrypoint] running db:migrate..."
bundle exec rails db:migrate

# 5. Frontend assets
# assets_public volume is mounted at public/assets (sub-path mount).
# Docker does NOT auto-initialize sub-path named volumes from image content.
# Instead, the image stores compiled assets in /home/git/assets-cache at build time.
# On first start (or after volume reset), copy the cache into the volume.
# Also recompile if the manifest is missing or tailwind.css is not referenced in it
# (handles stale volumes after adding/changing CSS).
_needs_assets=false
if [ -z "$(ls -A public/assets 2>/dev/null)" ]; then
  _needs_assets=true
elif [ ! -f public/assets/.manifest.json ] || ! grep -q '"tailwind.css"' public/assets/.manifest.json 2>/dev/null; then
  echo "[entrypoint] public/assets is stale (tailwind.css missing from manifest), recompiling..."
  _needs_assets=true
fi

if [ "$_needs_assets" = "true" ]; then
  if [ -d /home/git/assets-cache ] && [ -n "$(ls -A /home/git/assets-cache 2>/dev/null)" ] && \
     grep -q '"tailwind.css"' /home/git/assets-cache/.manifest.json 2>/dev/null; then
    echo "[entrypoint] populating public/assets from image cache..."
    cp -r /home/git/assets-cache/. public/assets/
  else
    echo "[entrypoint] precompiling assets..."
    SECRET_KEY_BASE_DUMMY=1 bundle exec rails assets:precompile
  fi
else
  echo "[entrypoint] public/assets already populated, skipping."
fi

# 6. Start Puma in the foreground as PID 1
echo "[entrypoint] starting puma..."
exec bundle exec puma -C /home/git/gitskiff/config/puma.rb -e "$RAILS_ENV"
