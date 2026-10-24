#!/usr/bin/env bash
# Select the complete dev stack or customer deployment without implicit overrides.
set -Eeuo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
mode=${1:-}
if [[ "$mode" != dev && "$mode" != prod ]]; then
  echo "Usage: $0 dev|prod [--infra] <docker compose arguments>" >&2
  exit 2
fi
shift
files=(-f "$root/docker/compose.yml" -f "$root/docker/compose.$mode.yml")
if [[ "${1:-}" == --infra ]]; then
  if [[ "$mode" != prod ]]; then
    echo "--infra is only available for prod; dev already includes all services" >&2
    exit 2
  fi
  files+=(-f "$root/docker/compose.infra.yml")
  shift
fi

if [[ "$mode" == dev ]]; then
  env_file=$root/docker/.env.dev
  [[ -f "$env_file" ]] || env_file=/dev/null
  # The Docker mode never loads the root .env or the production docker/.env.
  # DATA_DIR can instead be set explicitly in the shell; do not share prod data.
  if [[ "$env_file" == /dev/null ]]; then
    export DATA_DIR=${DATA_DIR:-$root/tmp/docker-dev}
  fi
else
  env_file=$root/docker/.env
  if [[ ! -f "$env_file" ]]; then
    echo "Create docker/.env and docker/config.yml first; see docs/deployment.md" >&2
    exit 1
  fi
fi

exec docker compose --project-directory "$root/docker" --env-file "$env_file" "${files[@]}" "$@"
