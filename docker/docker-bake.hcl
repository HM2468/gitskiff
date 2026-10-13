# file: docker-bake.hcl
# Builds every GitSkiff image in parallel from the repo root:
#   GITSKIFF_REVISION=$(git rev-parse --short HEAD) docker buildx bake -f docker/docker-bake.hcl
# Subsets: `... bake go` (git-gate, lfsd, mcp), `... bake gitaly`, `... bake rails`.
# go-base (the shared Go toolchain) is built on demand and passed to the Go
# targets as a named context, so it is never pulled from a registry.

variable "GITSKIFF_REVISION" {
  default = "unknown"
}

variable "TAG" {
  default = "latest"
}

group "default" {
  targets = ["rails", "gitaly", "go"]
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
  # gitskiff:base is the tag compose.yml uses today
  tags       = ["gitskiff/rails:${TAG}", "gitskiff:base"]
}

target "go-base" {
  context    = "."
  dockerfile = "docker/Dockerfile.go-base"
  tags       = ["gitskiff/go-base:${TAG}"]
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
  tags       = ["gitskiff/gitaly:${TAG}"]
}

target "go" {
  name       = svc
  matrix     = { svc = ["git-gate", "lfsd", "mcp"] }
  inherits   = ["_go"]
  dockerfile = "docker/Dockerfile.golang"
  target     = svc
  tags       = ["gitskiff/${svc}:${TAG}"]
}
