#!/usr/bin/env bash
# file: build.sh
# Builds the GitSkiff images at the last commit on main and, once every image
# of that version exists, records the version as GITSKIFF_REVISION in
# docker/.env, which compose runs:
#   docker/build.sh            # all images
#   docker/build.sh go rails   # bake targets / groups, see docker-bake.hcl
#
# The version is read from git only here, at build time. compose takes it from
# docker/.env, so the running version changes only with a successful build or
# a hand edit (rollback), never with a `git pull`, and the deploy host needs
# no git checkout.
set -Eeuo pipefail

cd "$(dirname "$0")/.."
env_file=docker/.env
images=(rails gitaly git-gate lfsd mcp)

revision=$(git rev-parse --short=7 main)

# The tag names a commit, but bake builds the working tree: refuse to build
# anything that is not exactly that commit.
if [ "$(git rev-parse HEAD)" != "$(git rev-parse main)" ]; then
  echo "[build] HEAD is not main ($revision); check out main first" >&2
  exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
  echo "[build] the working tree has uncommitted or untracked changes; the images would not match $revision" >&2
  git status --short >&2
  exit 1
fi

echo "[build] gitskiff images at $revision"
GITSKIFF_REVISION=$revision docker buildx bake -f docker/docker-bake.hcl --load "$@"

# A subset build leaves the other images without this tag: keep the version
# compose runs until all of them exist
for image in "${images[@]}"; do
  if ! docker image inspect "gitskiff/$image:$revision" >/dev/null 2>&1; then
    echo "[build] gitskiff/$image:$revision is not built yet; $env_file left unchanged"
    exit 0
  fi
done

if [ ! -f "$env_file" ]; then
  echo "[build] $env_file is missing: cp docker/.env.example $env_file (and docker/config.example.yml docker/config.yml), fill them in and set GITSKIFF_REVISION=$revision"
  exit 0
fi

# Replace the line in place (or append it); the rest of the file is kept as is
tmp=$(mktemp)
awk -v line="GITSKIFF_REVISION=$revision" '
  /^GITSKIFF_REVISION=/ { if (!done) print line; done = 1; next }
  { print }
  END { if (!done) print line }
' "$env_file" > "$tmp"
cat "$tmp" > "$env_file"
rm -f "$tmp"
echo "[build] $env_file: GITSKIFF_REVISION=$revision; apply with: docker compose -f docker/compose.yml up -d"
