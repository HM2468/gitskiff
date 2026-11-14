# Git Hook (pushguard)

Git server-side hooks, providing push validation for the Gitskiff code hosting platform.

**Build requirements**: Go 1.26.2+ (see `go.mod`); the first `make build` statically compiles libgit2 from source (requires cmake/gcc/pkg-config).

The three hooks are invoked by the git server (receive-pack/update) during a push. They obtain push context from environment variables (`GL_ID`/`GL_PWN`/`APP_SESSION`/`GIT_QUARANTINE_PATH`/`ENABLE_PUSH_CHECKS`), and fetch repository policy via HTTP calls to the authorization service.

## pre-receive

Gitaly's platform hook calls Rails `POST /api/v1/internal/allowed` before this custom hook. Rails owns branch permissions, file-size limits and commit rules. This custom hook retains the authorization call and client trace output.

### Client output
- Prints a welcome message (brand logo from config `app.logo`, default `GITSKIFF`)
> `Powered by GITSKIFF [#{VERSION}]`
- Prints the push trace ID
> `Push trace ID #{APP_SESSION}`

### Permission check
- Calls the authorization service `POST /api/v1/internal/authorize/hook`, with the request carrying: all pushed branches/tags, creation/deletion classification, user ID/key ID, app_session
- **Protected branches**: only admins may push
- **Read-only branches**: no one may push
- Authorization failure → the entire push is rejected

### Rails object validation
- The signed `/allowed` request supplies the quarantine environment through `GitObject::HookEnv`.
- Gitaly `ListAllBlobs` returns quarantined blob metadata, including the uncompressed size. Objects already in the main database are excluded via `CheckObjectsExist`.
- Without quarantine, `ListBlobs` traverses new revisions excluding all existing refs, with no 2000-blob cap. A missing or unreadable quarantine is an error, never a reason to skip checks.
- The stricter positive platform/repository file limit applies, in MB. Zero means unlimited; missing or invalid limits fail validation. No file-size fields are passed to the Go hook.
- Commit message, email suffix, registered email and ownership checks run on new commits through `list_new_commits(allow_quarantine: true)`, excluding objects already present in the main database. There is no 100-commit rejection limit.
- A 50-second validation budget bounds the checks. Rule violations return `status: false`; RPC failures and timeouts fail closed.
- Go no longer scans filesystem entries or parses pack/idx files. The previous compressed-size warnings have been removed.
- The integrated Gitaly stack currently supports SHA-1 pushes only. Removing this parser does not add SHA-256 support.

## update

A second, per-ref validation (ref content-level checks), triggered for each ref after pre-receive passes.

### Master switch
- `ENABLE_PUSH_CHECKS` defaults to true. Only explicit `false`, `0` or `no` disables update checks; `true`, `1` and `yes` enable them (case-insensitive). Empty or unrecognized values fail initialization.
- Authorization calls require `auth_timeout >= 1s`; omitted, zero, negative and sub-second timeouts are rejected. The shipped default is `10s`; zero never means unlimited authorization time.
- Both validation hooks accept only 2xx JSON responses with an explicit integer `result: 0`. Missing/null/wrong-type results, redirects, malformed/trailing JSON and HTTP errors reject the operation. Empty optional policies remain valid.

### Authorization
- Calls `POST /api/v1/internal/authorize/hkupdate` for read-only directory policy. Commit rules are enforced once per push by Rails `/allowed`.

### Read-only path check (`filterReadonlyDirs`)
- Available only for teams; only checks branch refs
- Walks the commit's file tree; a hit on a read-only directory/file (`dirs`) rejects the push
- Branch updates diff the old and new trees (checking only changed files); branch creation/deletion walks the full file tree of a single commit
- Only file paths are diffed; line contents are not enumerated. A rule matches the exact path and descendants at a `/` boundary, with or without a trailing `/`; `docs` does not match `docs-other`.
- Deleting a branch whose old tree contains a protected path is intentionally rejected. Remove the read-only rule first if deletion is intended. A rule for a path absent from that tree does not block deletion.

## post-receive

The executable is a compatibility no-op that drains stdin. Gitaly sends the
complete successful changes to Rails `/post_receive`; Rails persists one receipt
and enqueues one standard ActiveJob per push. There is no Redis configuration,
manual Sidekiq encoding, APP_SESSION dedup lock or branch-limit truncation here.
See [Rails delivery and recovery](../../docs/post_receive.md).

## Cross-cutting mechanisms (validation hooks)

- **Shared skeleton** (`internal/hookbase`): `-v/--version`, `-h/--help` argument handling, startup banner, unified config loading (yaml + `${APPDIR}` path expansion), unified run wrapper (deferred write of access/error logs, recording GLID, repo path, app_session, exit code, duration)
- **Logging**: separate access/error logs with UTC timestamps, unified format with hook name included, can share the same file; default paths are `${APPDIR}/logs/hook-access.log` and `hook-error.log`. Failed writes report the error and original record to stderr; this diagnostic fallback does not change the hook's authorization result.
- **Version injection**: at `make` build time, VERSION/BUILDTIME/BUILDCOMMIT/GOVERSION are injected via ldflags, visible via `-v`; `AGENT` (e.g. `update 1.1.23`) is used as the User-Agent for calls to the authorization service
- **Directory layout**: binaries live under `<prefix>/bin`, runtime config under `<prefix>/config/<hook>.yml`; `make install` only copies `.example` templates. Generate actual config explicitly as described in the build instructions. APPDIR is derived from the executable's location.

## Development & Deployment
- [Build instructions](./docs/development-guide.md)
- [Configuration guide](./docs/config.md)

## Technical details
- **[Pitfalls of timeout handling](./docs/timeout.md)**
- File-size and commit validation use Gitaly RPCs from Rails; update still uses libgit2 for read-only paths.

## Tech stack
- Go + [git2go](https://github.com/libgit2/git2go) (libgit2 v1.3.0, statically compiled)
- Custom hooks depend on Rails authorization (`/api/v1/internal/*`); they do not connect to Redis. Rails owns ActiveJob/Sidekiq delivery and recovery.

## References
- [Customizing Git - Git Hooks](https://git-scm.com/book/en/v2/Customizing-Git-Git-Hooks)
- [How to exit a goroutine (timeout scenario)](https://geektutu.com/post/hpg-timeout-goroutine.html)
