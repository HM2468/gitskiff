# file: docker-bake.hcl
# Builds every GitSkiff image in parallel from the repo root, on main. Run it
# through docker/build.sh, which sets the version and records it in
# docker/.env, or directly:
#   GITSKIFF_REVISION=$(git rev-parse --short=7 main) docker buildx bake -f docker/docker-bake.hcl --load
# Subsets: `... bake go` (git-gate, lfsd, mcp), `... bake gitaly`, `... bake web`
# (rails + gateway, always built together so their asset fingerprints match).
# `... bake ci` builds the Jenkins CI execution image; `... bake ci-stack` adds the
# optional Jenkins controller/agent images (compose.ci.yml, build-ci.sh). Neither
# is in the default group.
# go-base (the shared Go toolchain) is built on demand and passed to the Go
# targets as a named context, so it is never pulled from a registry.
# Local full-container development uses build-dev.sh, which overrides output
# tags to :dev without changing release tags or operator env files.

# The commit the images are built from: the first 7 hex digits of the last
# commit on main. It is the only tag of every image (no `latest`), so a tag
# always names exactly one build, and compose.yml selects it the same way.
variable "GITSKIFF_REVISION" {
  default = ""
  validation {
    condition     = can(regex("^[0-9a-f]{7}$", GITSKIFF_REVISION))
    error_message = "Set GITSKIFF_REVISION=$(git rev-parse --short=7 main)."
  }
}

group "default" {
  targets = ["web", "gitaly", "go"]
}

# The rails image and the gateway (nginx + the same build's precompiled
# assets) come from one Dockerfile run, sharing its assets:precompile stage
group "web" {
  targets = ["rails", "gateway"]
}

group "go" {
  targets = ["git-gate", "lfsd", "mcp"]
}

target "_common" {
  context = "."
  args = {
    GITSKIFF_REVISION = GITSKIFF_REVISION
  }
}

target "rails" {
  inherits   = ["_common"]
  dockerfile = "docker/Dockerfile.rails"
  target     = "rails"
  tags       = ["gitskiff/rails:${GITSKIFF_REVISION}"]
}

target "gateway" {
  inherits   = ["_common"]
  dockerfile = "docker/Dockerfile.rails"
  target     = "gateway"
  tags       = ["gitskiff/gateway:${GITSKIFF_REVISION}"]
}

target "go-base" {
  context    = "."
  dockerfile = "docker/Dockerfile.go-base"
  tags       = ["gitskiff/go-base:${GITSKIFF_REVISION}"]
}

# Go targets resolve `FROM gitskiff/go-base` to the go-base target
target "_go" {
  inherits = ["_common"]
  contexts = {
    "gitskiff/go-base" = "target:go-base"
  }
}

target "gitaly" {
  inherits   = ["_go"]
  dockerfile = "docker/Dockerfile.gitaly"
  tags       = ["gitskiff/gitaly:${GITSKIFF_REVISION}"]
}

target "go" {
  name       = svc
  matrix     = { svc = ["git-gate", "lfsd", "mcp"] }
  inherits   = ["_go"]
  dockerfile = "docker/Dockerfile.golang"
  target     = svc
  tags       = ["gitskiff/${svc}:${GITSKIFF_REVISION}"]
}

# Jenkins CI execution image (toolchain only, no application code)
target "ci" {
  inherits   = ["_go"]
  dockerfile = "docker/Dockerfile.ci"
  tags       = ["gitskiff/ci:${GITSKIFF_REVISION}"]
}

# Optional Jenkins stack (compose.ci.yml): controller and SSH build agent
target "_jenkins" {
  inherits   = ["_common"]
  dockerfile = "docker/Dockerfile.jenkins"
}

target "jenkins" {
  inherits = ["_jenkins"]
  target   = "controller"
  tags     = ["gitskiff/jenkins:${GITSKIFF_REVISION}"]
}

target "jenkins-agent" {
  inherits = ["_jenkins"]
  target   = "agent"
  tags     = ["gitskiff/jenkins-agent:${GITSKIFF_REVISION}"]
}

group "ci-stack" {
  targets = ["ci", "jenkins", "jenkins-agent"]
}
