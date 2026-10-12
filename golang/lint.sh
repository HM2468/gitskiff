#!/usr/bin/env bash
# One-key lint for all Go modules under golang/.
#
# Usage:
#   ./lint.sh          # check only (gofmt -l + go vet + golangci-lint if installed)
#   ./lint.sh --fix    # auto-fix formatting (gofmt -w / goimports -w), then re-check
#   ./lint.sh gitaly   # lint only the given module(s) by directory name

set -u

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
export GOPROXY="${GOPROXY:-https://goproxy.cn,direct}"

FIX=0
TARGETS=()
for arg in "$@"; do
  case "$arg" in
    --fix) FIX=1 ;;
    -h|--help)
      sed -n '2,8p' "$0"; exit 0 ;;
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

# Locate tools.
GO_BIN="$(command -v go || true)"
GOFMT_BIN="${GO_BIN%/go}/gofmt"
GOLANGCI_BIN="$(command -v golangci-lint || true)"
if [ -z "$GOLANGCI_BIN" ] && [ -x "$ROOT_DIR/gitaly/_build/tools/golangci-lint" ]; then
  GOLANGCI_BIN="$ROOT_DIR/gitaly/_build/tools/golangci-lint"
fi

FAILED=0
for name in "${MODULES[@]}"; do
  dir="$ROOT_DIR/$name"
  echo "==> [${name}] gofmt"
  if [ "$FIX" -eq 1 ]; then
    unfixed="$("$GOFMT_BIN" -w "$dir" 2>&1)"
    [ -n "$unfixed" ] && { echo "$unfixed"; FAILED=1; }
  else
    unformatted="$(cd "$dir" && "$GOFMT_BIN" -l . 2>&1)"
    if [ -n "$unformatted" ]; then
      echo "not gofmt-formatted:"
      echo "$unformatted"
      FAILED=1
    fi
  fi

  echo "==> [${name}] go vet"
  if ! (cd "$dir" && go vet ./... 2>&1); then
    FAILED=1
  fi

  # A module that pins its own golangci-lint (make lint installs it into
  # _build/tools) is linted with that binary and its own config.
  MODULE_GOLANGCI="$GOLANGCI_BIN"
  if [ -x "$dir/_build/tools/golangci-lint" ]; then
    MODULE_GOLANGCI="$dir/_build/tools/golangci-lint"
  fi

  if [ -n "$MODULE_GOLANGCI" ]; then
    echo "==> [${name}] golangci-lint"
    # Modules without their own .golangci.yml fall back to the shared style
    # config managed at the golang/ root.
    CONFIG_OPT=()
    if [ ! -f "$dir/.golangci.yml" ] && [ -f "$ROOT_DIR/.golangci.yml" ]; then
      CONFIG_OPT=(--config "$ROOT_DIR/.golangci.yml")
    fi
    if [ "$FIX" -eq 1 ]; then
      if ! (cd "$dir" && "$MODULE_GOLANGCI" run --fix "${CONFIG_OPT[@]+"${CONFIG_OPT[@]}"}" ./... 2>&1); then
        FAILED=1
      fi
    else
      if ! (cd "$dir" && "$MODULE_GOLANGCI" run "${CONFIG_OPT[@]+"${CONFIG_OPT[@]}"}" ./... 2>&1); then
        FAILED=1
      fi
    fi
  else
    echo "==> [${name}] golangci-lint: skipped (not installed)"
  fi
done

echo
if [ "$FAILED" -ne 0 ]; then
  echo "lint FAILED for: ${MODULES[*]}"
  exit 1
fi
echo "lint OK for: ${MODULES[*]}"
