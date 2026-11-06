# CLAUDE.md

Git server-side hooks (Git Hook, project name pushguard), providing push validation and push event dispatch for the Gitskiff code hosting platform.

## Build & Verify

```shell
# Full build (first pulls libgit2 v1.3.0 from github and compiles it statically; requires cmake/gcc/pkg-config)
make

# Debug build (outputs a large amount of debug information to the client)
make debug

# Mirror available when network access is restricted:
make libgit2 LIBGIT2_REPO_URL=https://ghproxy.net/https://github.com/libgit2/libgit2.git

# Compile check only (requires libgit2 to already be present, with PKG_CONFIG_PATH pointing at its pkgconfig)
export PKG_CONFIG_PATH=$(pwd)/_build/deps/libgit2/install./op/lib/pkgconfig
GOPROXY=https://goproxy.cn,direct go build -tags "static,system_libgit2" ./...
GOPROXY=https://goproxy.cn,direct go vet -tags "static,system_libgit2" ./...
```

- The module name is the local path `pushguard` (no domain); imports are written directly as `pushguard/internal/...`
- git2go (v33, cgo) must be compiled with `-tags "static,system_libgit2"`; artifacts land in `_build/bin/`
- macOS compatibility is handled automatically by the Makefile: on Darwin, libgit2 uses the system zlib instead (the bundled zlib is incompatible with newer clang/macOS SDKs), and the secondary GNU build-id injection is skipped (the Apple linker's `-B` is limited to 16 bits); Linux production builds still use the bundled zlib with full static linking

## Architecture

```
cmd/<hook>/          # The three git hooks, entry point + business logic in the same directory: pre-receive / update / post-receive
internal/
  hookbase/          # Shared skeleton: -v/-h args, banner, yaml config loading, ${APPDIR} expansion, unified run log wrapper
  hookcontext/       # Builds the hook context from environment variables (GL_ID/GL_PWN/APP_SESSION/storage name/quarantine path, etc.) and stdin
  auth/              # Calls the authorization service (/api/v3/internal/*), parses push policy
  debug/             # Build-tag (DEBUG) gated diagnostic output, with ANSI colors
  log/               # Unified-format access/error logging, AppDir() (install directory derivation and ${APPDIR} expansion)
config/              # Example yaml config for each hook, generated from .example after install
```

## Key conventions

- **Runtime environment variables**: hooks are driven by the git server (receive-pack) via environment variables such as `key-<id>`/`user-<id>` (GL_ID), GL_PWN, APP_SESSION, ENABLE_PUSH_CHECKS, etc.; these must be injected manually when testing. The storage name is read from `APP_STORAGE_NAME` (injected by gitaly, falling back to the legacy name `GIT_STORAGE_NAME`); the quarantine location is resolved from `GIT_OBJECT_DIRECTORY` first (gitaly layout, absolute path), falling back to `GIT_QUARANTINE_PATH` (native git quarantine, located at `<repo>/objects/<dir>`)
- **APPDIR mechanism**: config and log paths are expanded via `${APPDIR}`; `utils.AppDir()` takes the directory containing the executable (or its parent if under bin/), preserving the `<prefix>/bin` + `<prefix>/config` layout in container deployments
- **Protocol fields are a cross-system contract**: renaming fields in the authorization request/response JSON or the sidekiq event payload affects the server side and must be kept in sync with it

## Removed features (do not reintroduce)

proc-receive (automatic PR creation for review branches), force-push grace count, distribution packaging, commit_filter (minimize_diff/skip_has_contains), Jira/Polarion commit message filtering, private email checks, repo total size limit (project_limitsize), the post-receive create-PR URL hint, GOPRIVATE config, remote diff extended filter (remote_extend_filter), i18n (client-facing text is now hardcoded in English).
