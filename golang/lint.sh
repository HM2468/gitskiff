#!/usr/bin/env bash
# gofmt and golangci-lint (pinned by bin/golangci-lint) for all Go modules under
# golang/. Each module's .golangci.yml applies, else golang/.golangci.yml.
#
# Usage:
#   ./lint.sh          # check
#   ./lint.sh --fix    # reformat and apply the linters' fixes, then report
#   ./lint.sh gitaly   # only the given module(s), by directory name

set -u

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
LINT="$ROOT_DIR/../bin/golangci-lint"
export GOPROXY="${GOPROXY:-https://goproxy.cn,direct}"

FIX=0
TARGETS=()
for arg in "$@"; do
  case "$arg" in
    --fix) FIX=1 ;;
    -h|--help)
      sed -n '2,9p' "$0"; exit 0 ;;
    *) TARGETS+=("$arg") ;;
  esac
done

# Discover modules: every directory directly under golang/ containing a go.mod.
MODULES=()
for dir in "$ROOT_DIR"/*/; do
  [ -f "$dir/go.mod" ] || continue
  name="$(basename "$dir")"
  if [ ${#TARGETS[@]} -gt 0 ]; then
    # shellcheck disable=SC2076
    [[ " ${TARGETS[*]} " =~ " $name " ]] || continue
  fi
  MODULES+=("$name")
done
if [ ${#MODULES[@]} -eq 0 ]; then
  echo "error: no Go modules found (targets: ${TARGETS[*]:-all})" >&2
  exit 1
fi

FAILED=()
for name in "${MODULES[@]}"; do
  echo "==> [${name}]"
  (
    cd "$ROOT_DIR/$name" || exit 1
    status=0

    # Tracked files only: build directories hold downloaded sources
    [ "$FIX" -eq 1 ] && git ls-files -z -- '*.go' | xargs -0 gofmt -w
    unformatted="$(git ls-files -z -- '*.go' | xargs -0 gofmt -l)" || status=1
    if [ -n "$unformatted" ]; then
      echo "not gofmt-formatted:"
      echo "$unformatted"
      status=1
    fi

    args=()
    [ "$FIX" -eq 1 ] && args+=(--fix)
    case "$name" in
      gitaly) args+=(--build-tags continuous_profiler_stackdriver) ;;
      git-hook)
        # git2go links the libgit2 that the module's Makefile builds
        pkgconfig="$PWD/_build/deps/libgit2/install./op/lib/pkgconfig"
        if [ ! -f "$pkgconfig/libgit2.pc" ]; then
          echo "libgit2 is not built: run make -C golang/git-hook libgit2"
          exit 1
        fi
        export PKG_CONFIG_PATH="$pkgconfig"
        args+=(--build-tags static,system_libgit2)
        ;;
    esac
    "$LINT" run "${args[@]+"${args[@]}"}" ./... || status=1
    exit "$status"
  ) || FAILED+=("$name")
done

echo
if [ ${#FAILED[@]} -ne 0 ]; then
  echo "lint FAILED for: ${FAILED[*]}"
  exit 1
fi
echo "lint OK for: ${MODULES[*]}"
