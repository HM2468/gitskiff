#!/usr/bin/env bash
# file: rebuild-rails.sh
# Fast iteration loop for the running compose stack: rebuild ONLY the rails
# image and its gateway (the same build's assets, so their fingerprints
# match) from the current working tree and recreate both services:
#   docker/rebuild-rails.sh
#
# Unlike build.sh (release flow: refuses a dirty tree, tags by commit,
# records the version in docker/.env), this script reuses the revision
# already set in docker/.env as the tag, so no .env edit is needed: bake
# overwrites the tag and `compose up -d` recreates the container because the
# image ID changed. Warm-cache rebuild of a source-only change takes ~10s.
#
# Still needs the full build.sh flow (all images, committed revision) when:
# Gemfile / dockerfiles / Go code change, or before pushing images anywhere.
set -Eeuo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

revision=$(sed -n 's/^GITSKIFF_REVISION=//p' docker/.env)
if [ -z "$revision" ]; then
  echo "[rebuild-rails] GITSKIFF_REVISION missing in docker/.env" >&2
  exit 1
fi

echo "[rebuild-rails] building gitskiff/rails:$revision and gitskiff/gateway:$revision from the working tree..."
time GITSKIFF_REVISION=$revision docker buildx bake -f docker/docker-bake.hcl --load web

echo "[rebuild-rails] recreating the rails and gateway services..."
docker/compose.sh prod up -d rails gateway
docker/compose.sh prod ps rails gateway
