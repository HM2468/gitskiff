#!/usr/bin/env bash
# Build the optional Jenkins CI stack images (gitskiff/ci, gitskiff/jenkins,
# gitskiff/jenkins-agent) from the current working tree with :dev tags.
# --push also copies gitskiff/ci into the stack's Registry, where the DinD
# daemon pulls it from; the `registry` service must be running for that.
set -Eeuo pipefail
cd "$(dirname "$0")/.."
push=false
case "${1:-}" in
  "") ;;
  --push) push=true ;;
  *) echo "Usage: $0 [--push]" >&2; exit 2 ;;
esac
revision=$(git rev-parse --short=7 HEAD)
export GITSKIFF_REVISION=$revision
docker buildx bake -f docker/docker-bake.hcl --load \
  --set ci.tags=gitskiff/ci:dev \
  --set jenkins.tags=gitskiff/jenkins:dev \
  --set jenkins-agent.tags=gitskiff/jenkins-agent:dev \
  --set go-base.tags=gitskiff/go-base:dev \
  ci-stack
if $push; then
  # Loopback registries need no insecure-registries entry on the host daemon
  docker tag gitskiff/ci:dev 127.0.0.1:5001/gitskiff/ci:dev
  docker push 127.0.0.1:5001/gitskiff/ci:dev
fi
