# file: docker-bake.hcl
# Builds every GitSkiff image in parallel from the repo root:
#   GITSKIFF_REVISION=$(git rev-parse --short HEAD) docker buildx bake -f docker/docker-bake.hcl
# Subsets: `... bake go` (git-gate, lfsd, mcp), `... bake gitaly`, `... bake rails`.

# One git image for rails and gitaly, so both run the same git version;
# set it to a digest to pin it
variable "GIT_IMAGE" {
  default = "bitnami/git:latest"
}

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
  args       = { GIT_IMAGE = GIT_IMAGE }
  # gitskiff:base is the tag compose.yml uses today
  tags       = ["gitskiff/rails:${TAG}", "gitskiff:base"]
}

target "gitaly" {
  inherits   = ["_common"]
  dockerfile = "docker/Dockerfile.gitaly"
  args       = { GIT_IMAGE = GIT_IMAGE }
  tags       = ["gitskiff/gitaly:${TAG}"]
}

target "go" {
  name       = svc
  matrix     = { svc = ["git-gate", "lfsd", "mcp"] }
  inherits   = ["_common"]
  dockerfile = "docker/Dockerfile.golang"
  target     = svc
  tags       = ["gitskiff/${svc}:${TAG}"]
}
