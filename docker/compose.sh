#!/usr/bin/env bash
# Select the complete dev stack, customer deployment, or the optional Jenkins
# CI stack without implicit overrides.
set -Eeuo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
mode=${1:-}
if [[ "$mode" != dev && "$mode" != prod && "$mode" != ci ]]; then
  echo "Usage: $0 dev [--ci] | prod [--infra] | ci <docker compose arguments>" >&2
  exit 2
fi
shift
if [[ "$mode" == ci ]]; then
  # Standalone Jenkins stack next to native bin/dev
  files=(-f "$root/docker/compose.ci.yml" -f "$root/docker/compose.ci.native.yml")
else
  files=(-f "$root/docker/compose.yml" -f "$root/docker/compose.$mode.yml")
fi
if [[ "${1:-}" == --infra ]]; then
  if [[ "$mode" != prod ]]; then
    echo "--infra is only available for prod; dev already includes all services" >&2
    exit 2
  fi
  files+=(-f "$root/docker/compose.infra.yml")
  shift
elif [[ "${1:-}" == --ci ]]; then
  if [[ "$mode" != dev ]]; then
    echo "--ci is only available for dev; customer deployments use their own Jenkins (integrations/jenkins/README.md)" >&2
    exit 2
  fi
  files+=(-f "$root/docker/compose.ci.yml")
  shift
fi

if [[ "$mode" == dev || "$mode" == ci ]]; then
  env_file=$root/docker/.env.$mode
  [[ -f "$env_file" ]] || env_file=/dev/null
  # The Docker mode never loads the root .env or the production docker/.env.
  # DATA_DIR can instead be set explicitly in the shell; do not share prod data.
  if [[ "$env_file" == /dev/null ]]; then
    export DATA_DIR=${DATA_DIR:-$root/tmp/docker-$mode}
  fi
else
  env_file=$root/docker/.env
  if [[ ! -f "$env_file" ]]; then
    echo "Create docker/.env and docker/config.yml first; see docs/operations/deployment.md" >&2
    exit 1
  fi
fi

exec docker compose --project-directory "$root/docker" --env-file "$env_file" "${files[@]}" "$@"
