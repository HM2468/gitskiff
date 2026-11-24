#!/usr/bin/env bash
# Build the current working tree with Docker only; never overwrite release tags.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
revision=$(git rev-parse --short=7 HEAD)
export GITSKIFF_REVISION=$revision
exec docker buildx bake -f docker/docker-bake.hcl --load \
  --set rails.tags=gitskiff/rails:dev \
  --set gateway.tags=gitskiff/gateway:dev \
  --set gitaly.tags=gitskiff/gitaly:dev \
  --set git-gate.tags=gitskiff/git-gate:dev \
  --set lfsd.tags=gitskiff/lfsd:dev \
  --set mcp.tags=gitskiff/mcp:dev \
  --set go-base.tags=gitskiff/go-base:dev
