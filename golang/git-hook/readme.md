# Git Hook (pushguard)

Git server-side hooks, providing push validation and push event dispatch for the Gitskiff code hosting platform.

**Build requirements**: Go 1.26+ (consistent with the other projects under `golang/`); the first `make build` statically compiles libgit2 from source (requires cmake/gcc/pkg-config).

The three hooks are invoked by the git server (receive-pack/update) during a push. They obtain push context from environment variables (`GL_ID`/`GL_PWN`/`APP_SESSION`/`GIT_QUARANTINE_PATH`/`ENABLE_PUSH_CHECKS`), and fetch repository policy via HTTP calls to the authorization service.

## pre-receive

The main entry point for a push: ref-level permission checks + large file detection in the pushed content.

### Client output
- Prints a welcome message (brand logo from config `app.logo`, default `GITSKIFF`)
> `Powered by GITSKIFF [#{VERSION}]`
- Prints the push trace ID
> `Push trace ID #{APP_SESSION}`

### Permission check
- Calls the authorization service `POST /api/v3/internal/authorize/hook`, with the request carrying: all pushed branches/tags, creation/deletion classification, user ID/key ID, app_session
- **Protected branches**: only admins may push
- **Read-only branches**: no one may push
- Authorization failure → the entire push is rejected

### Large file detection
Runs only when a quarantine directory exists (`GIT_QUARANTINE_PATH`; a non-quarantined push has no new objects, so this is skipped). Quotas come from the authorization response:
> 1. `file_limitsize`: the per-file limit from the namespace quota
> 2. `uflimit`: the "limit single file size" setting from the repo's push rules (takes precedence)

Detection method:
- **Loose objects**: iterates the `objects/` quarantine directory, comparing each file's size (computed in disk blocks, 512B aligned)
- **Packed objects**: parses the push pack's `.idx` index (supports both v1/v2, auto-detecting sha1/sha256 object formats); each object's size is computed from the difference between object offsets; large offsets go through the 64-bit extended table
- Any object exceeding the limit → the push is rejected, with the object sha and actual/limit size printed
- **Warning** (does not reject): objects exceeding 50% of the single-file limit are summarized at the end of the push, with a file list and a `git rev-list --objects --all | grep <oid>` locating command

## update

A second, per-ref validation (ref content-level checks), triggered for each ref after pre-receive passes.

### Master switch
- When the environment variable `ENABLE_PUSH_CHECKS` is not enabled, all checks in the update hook are skipped (for compatibility with the legacy git server flow)

### Authorization
- Calls `POST /api/v3/internal/authorize/hkupdate` to fetch the push policy for the repository (read-only directories, commit message regex, email rules, author name)

### Commit-level checks (`filterEmailAndMessage`)
Each commit in the newly pushed range is checked in order (for a new branch, the starting point is the merge-base with HEAD; any failure rejects the push):
> 1. **Commit message regex**: the commit message must match the regex configured in the push rules (`cmrule`)
> 2. **Email consistency**: when `accheck` is enabled, the commit's author and committer emails must match
> 3. **Author name match**: when `expect_author_name` is configured, the commit's author name must match it exactly (a compliance scenario, to prevent anonymous authorship)

### Read-only path check (`filterReadonlyDirs`)
- Available only for teams; only checks branch refs
- Walks the commit's file tree; a hit on a read-only directory/file (`dirs`) rejects the push
- Branch updates diff the old and new trees (checking only changed files); branch creation/deletion walks the full file tree of a single commit

## post-receive

Event dispatch after a successful push; makes no rejection decisions.

### Push event delivery
- Connects to the sidekiq redis (single-node normal mode or sentinel mode, from the `sidekiq_redis` config)
- Iterates the pushed refs (branches/tags only; refs where oldrev == newrev are skipped), generating an ActiveJob-wrapped `Git::PostReceiveJob` task message for each ref, `RPUSH`ed to the `queue:post_receive` queue (Sidekiq 8, no redis namespace), for consumption by the main site's sidekiq
- Event payload: repo path, oldrev/newrev, refname, user identifier (GL_ID), plus `app_session` (the key name must match what the Rails PostReceiveJob reads for its dedup lock), `force_push`, `storage_name`
- **Force push detection**: if `newrev` is not a descendant of `oldrev` (via git DescendantOf), it is classified as a force push, and the event carries the `force_push` flag
- After the main site consumes the event: it generates a push activity feed entry, updates contribution stats, and updates/closes the associated PR

### Push count limit
- `app.branch_limit`: the maximum number of refs processed per push (default configured as 50); refs beyond this are truncated, to prevent event storms

## Cross-cutting mechanisms (shared by all hooks)

- **Shared skeleton** (`internal/hookbase`): `-v/--version`, `-h/--help` argument handling, startup banner, unified config loading (yaml + `${APPDIR}` path expansion), unified run wrapper (deferred write of access/error logs, recording GLID, repo path, app_session, exit code, duration)
- **Logging**: separate access/error logs, unified format with hook name included, can share the same file; default paths are `${APPDIR}/logs/hook-access.log` and `hook-error.log`
- **Version injection**: at `make` build time, VERSION/BUILDTIME/BUILDCOMMIT/GOVERSION are injected via ldflags, visible via `-v`; `AGENT` (e.g. `update 1.1.23`) is used as the User-Agent for calls to the authorization service
- **Directory layout**: binaries live under `<prefix>/bin`, config under `<prefix>/config/<hook>.yml` (generated from `.example`); APPDIR is derived from the executable's location

## Development & Deployment
- [Build instructions](./docs/development-guide.md)
- [Configuration guide](./docs/config.md)

## Technical details
- **[Pitfalls of timeout handling](./docs/timeout.md)**
- Parses the pack idx to detect large files in a push

## Tech stack
- Go + [git2go](https://github.com/libgit2/git2go) (libgit2 v1.3.0, statically compiled)
- Depends on the authorization service (`/api/v3/internal/*`) and sidekiq redis

## References
- [Customizing Git - Git Hooks](https://git-scm.com/book/en/v2/Customizing-Git-Git-Hooks)
- [How to exit a goroutine (timeout scenario)](https://geektutu.com/post/hpg-timeout-goroutine.html)
