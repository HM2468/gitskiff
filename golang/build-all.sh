#!/usr/bin/env bash
#
# Build every Go component of GitSkiff in one run:
#
#   gitaly    -> _build/bin/gitaly (+ helpers)
#   git-gate  -> _build/bin/{http-gate,ssh-gate}
#   git-lfs   -> _build/bin/lfsd
#   mcp       -> _build/bin/gitskiff-mcp
#   git-hook  -> _build/ (pushguard hooks + hook.d symlinks; builds libgit2
#               with cmake on the first run)
#
# Usage:
#   ./build-all.sh                 # build everything
#   ./build-all.sh gitaly mcp      # build a subset
#   ./build-all.sh -h              # help
#
# Before building, the script checks the toolchain (go >= 1.26, make, git,
# a C compiler, cmake for git-hook) and that the Go module proxy is reachable,
# with hints for proxy / mirror setup behind a firewall.

set -euo pipefail

SCRIPT_PATH=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
cd "$(dirname "$SCRIPT_PATH")"

ALL_COMPONENTS=(gitaly git-gate git-lfs mcp git-hook)
MIN_GO_MAJOR=1
MIN_GO_MINOR=26

# --- output helpers ---------------------------------------------------------

info()  { printf '\033[34m==>\033[0m %s\n' "$*"; }
ok()    { printf '\033[32m  ok\033[0m %s\n' "$*"; }
warn()  { printf '\033[33m  !! %s\033[0m\n' "$*"; }
fail()  { printf '\033[31m  xx %s\033[0m\n' "$*" >&2; exit 1; }

usage() {
  sed -n '2,20p' "$SCRIPT_PATH" | sed 's/^# \{0,1\}//'
  exit 0
}

# --- preflight checks -------------------------------------------------------

check_tool() {
  local tool=$1 hint=$2
  if command -v "$tool" >/dev/null 2>&1; then
    ok "$tool found: $(command -v "$tool")"
  else
    fail "$tool not found in PATH. $hint"
  fi
}

check_go_version() {
  local raw version major minor
  raw=$(go version 2>/dev/null) || fail "go is not executable"
  # "go version go1.26.3 darwin/arm64" -> "1.26.3" (drop rc/devel suffixes)
  version=$(printf '%s' "$raw" | awk '{print $3}' | sed 's/^go//' | sed 's/[^0-9.].*$//')
  major=${version%%.*}
  minor=${version#*.}; minor=${minor%%.*}
  if [ "${major:-0}" -lt "$MIN_GO_MAJOR" ] || \
     { [ "${major:-0}" -eq "$MIN_GO_MAJOR" ] && [ "${minor:-0}" -lt "$MIN_GO_MINOR" ]; }; then
    fail "go ${MIN_GO_MAJOR}.${MIN_GO_MINOR}+ is required, found ${version:-unknown} (${raw}).
       Install or upgrade: brew install go   (macOS)
                           see https://go.dev/dl/"
  fi
  ok "go ${version} (>= ${MIN_GO_MAJOR}.${MIN_GO_MINOR})"
}

# Probe a URL with curl when available; print a proxy hint when it is not
# reachable. $1 = url, $2 = what it is needed for.
check_reachable() {
  local url=$1 needed_for=$2
  command -v curl >/dev/null 2>&1 || { warn "curl not found, skipping reachability check for $url"; return 0; }
  if curl -sI -m 8 -o /dev/null "$url"; then
    ok "$url reachable"
  else
    warn "$url is NOT reachable (needed for $needed_for)."
    warn "Fix one of:"
    warn "  export GOPROXY=https://goproxy.cn,https://proxy.golang.org,direct   # module mirror"
    warn "  export HTTPS_PROXY=http://<your-proxy>:<port>                       # corporate proxy"
    warn "The build may still succeed if the modules are already in the local cache."
  fi
}

preflight() {
  info "Checking build environment"

  check_tool go    "Install Go ${MIN_GO_MAJOR}.${MIN_GO_MINOR}+: brew install go, or https://go.dev/dl/"
  check_tool make  "macOS: xcode-select --install; Ubuntu: apt-get install build-essential"
  check_tool git   "macOS: xcode-select --install; Ubuntu: apt-get install git"
  check_tool cc    "A C compiler is required (git-hook builds libgit2). macOS: xcode-select --install; Ubuntu: apt-get install build-essential"
  check_tool cmake "git-hook builds libgit2 with cmake. macOS: brew install cmake; Ubuntu: apt-get install cmake"

  check_go_version

  # Module proxy: go env GOPROXY wins over the environment; probe the first
  # entry. The per-component Makefiles already fall back to goproxy.cn first.
  local goproxy first_url
  goproxy=$(go env GOPROXY 2>/dev/null || echo "")
  if [ -z "$goproxy" ]; then
    warn "GOPROXY is empty; 'go build' will download modules directly."
    check_reachable "https://proxy.golang.org" "Go module downloads"
  else
    first_url=$(printf '%s' "$goproxy" | cut -d, -f1)
    case "$first_url" in
      direct) ok "GOPROXY=direct (no proxy configured)" ;;
      off)    warn "GOPROXY=off: builds only work with a warm module cache" ;;
      *)      check_reachable "$first_url" "Go module downloads" ;;
    esac
  fi

  # git-hook clones libgit2 from GitHub on its first build.
  if [[ " ${COMPONENTS[*]} " == *" git-hook "* ]]; then
    check_reachable "https://github.com" "the git-hook libgit2 source checkout"
  fi
}

# --- per-component builds ---------------------------------------------------

build_gitaly() {
  info "[1] gitaly"
  make -C gitaly
}

build_git_gate() {
  info "[2] git-gate (http-gate, ssh-gate)"
  make -C git-gate build
}

build_git_lfs() {
  info "[3] git-lfs (lfsd)"
  make -C git-lfs build
}

build_mcp() {
  info "[4] mcp (gitskiff-mcp)"
  make -C mcp build
}

build_git_hook() {
  info "[5] git-hook (pushguard hooks + hook.d symlinks)"
  make -C git-hook build
  make -C git-hook hookd PREFIX=_build
  mkdir -p git-hook/_build/logs git-hook/_build/config
}

# --- main --------------------------------------------------------------------

COMPONENTS=()
for arg in "$@"; do
  case "$arg" in
    -h|--help) usage ;;
    *)  if [[ " ${ALL_COMPONENTS[*]} " == *" $arg "* ]]; then
          COMPONENTS+=("$arg")
        else
          fail "unknown component '$arg' (expected one of: ${ALL_COMPONENTS[*]})"
        fi ;;
  esac
done
[ ${#COMPONENTS[@]} -gt 0 ] || COMPONENTS=("${ALL_COMPONENTS[@]}")

start=$SECONDS
preflight

for c in "${COMPONENTS[@]}"; do
  "build_${c//-/_}"
done

elapsed=$((SECONDS - start))
info "Done in ${elapsed}s. Binaries:"
[ -d gitaly/_build/bin ]    && ls gitaly/_build/bin/*    | sed 's/^/    /'
[ -d git-gate/_build/bin ]  && ls git-gate/_build/bin/*  | sed 's/^/    /'
[ -d git-lfs/_build/bin ]   && ls git-lfs/_build/bin/*   | sed 's/^/    /'
[ -d mcp/_build/bin ]       && ls mcp/_build/bin/*       | sed 's/^/    /'
[ -d git-hook/_build ]      && find git-hook/_build -maxdepth 1 -type d | sed 's/^/    /'
info "Restart bin/dev to run the new binaries."
