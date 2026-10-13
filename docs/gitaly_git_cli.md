# Why Gitaly shells out to the git CLI

Gitaly does almost no git data processing in Go. Reading objects, diffs, merges,
ref updates, clone / fetch / push are all done by spawning the `git` binary.
Go provides the service layer around it: gRPC, auth, concurrency control,
caching and metrics. This note explains why that design is right for a server,
and how the two obvious concerns — process spawn cost and process count — are
handled.

## git is a server program, not only a CLI

The server side of git has always been part of git itself:

| Operation | What runs on the server |
|-----------|-------------------------|
| clone / fetch | `git upload-pack` — negotiates and builds the pack |
| push | `git receive-pack` — receives the pack and updates refs |
| HTTP transport | `git http-backend`, or a wrapper (Gitaly) around the two above |
| SSH transport | sshd runs `git-upload-pack` / `git-receive-pack` |

When a user runs `git clone`, the other end is normally another git process.
GitHub, GitLab and kernel.org all serve repositories this way; Gitaly wraps
those processes behind gRPC.

## Why not an in-process git library

GitLab tried that path: Rails used Rugged (libgit2) over NFS, and early Gitaly
relied on gitaly-ruby and libgit2 (git2go). All of it was later replaced by the
git CLI, for three reasons.

- **Correctness.** git is the reference implementation of the on-disk format and
  the wire protocol. New features land there first (protocol v2, partial clone,
  reftable, SHA-256); other implementations lag and differ in subtle ways. A
  merge or diff result that differs from the user's local git is a real bug.
- **Performance.** git is heavily optimized C. The server-critical optimizations —
  pack bitmaps, delta reuse, commit-graph, multi-pack-index, repack — are most
  complete in git; libgit2 is slower on large repositories.
- **Isolation.** Each operation is a separate process: it can get its own timeout,
  be killed on its own, and be confined by a per-repository cgroup. A huge repo
  exhausting memory kills one git process, not the whole Gitaly server. With an
  in-process library a leak or crash takes the service down.

The same reasoning applies to Rust bindings such as git2-rs: they wrap libgit2
and inherit its gaps (no server-side upload-pack / receive-pack, incomplete
maintenance and pack features), so a rewrite on top of them ends up shelling out
to git anyway.

## Concern 1: process spawn cost

A fork/exec costs on the order of milliseconds. That matters only for
high-frequency small operations, and those are not done one process per call:

- **Long-running batch processes.** `git cat-file --batch` starts once and then
  answers object requests over stdin/stdout. Gitaly caches and reuses these
  processes per repository (`catfile_cache_size` in `config.toml`), so reading
  thousands of objects costs a single spawn.
- **Plumbing commands built for programs.** git separates porcelain (for humans)
  from plumbing (for programs, stable machine-readable output: `-z`, `--batch`,
  `--stdin`). Gitaly uses plumbing only; e.g. `update-ref --stdin` changes many
  refs in one process, as a transaction.
- **Heavy operations are one process anyway.** A clone negotiates, compresses and
  streams megabytes to gigabytes; the spawn cost is noise next to pack
  generation and IO. For many identical concurrent clones (CI), the
  pack-objects cache computes the pack once.
- **Fix it upstream.** GitLab and GitHub engineers contribute server-oriented
  features to git itself instead of working around it — e.g.
  `cat-file --batch-command`, `merge-tree --write-tree` (merge in a bare repo
  without a worktree), reftable, bitmap improvements.

## Concern 2: process count limits

Spawning a process per request could exhaust PIDs, file descriptors or memory
under load. Gitaly bounds the number of concurrent git processes at several
layers, all configured in `golang/gitaly/config.toml`:

- **Per-RPC concurrency limiter** (`[[concurrency]]`): `max_per_repo` caps
  in-flight calls of one RPC per repository; excess calls wait in a bounded queue
  (`max_queue_size`, `max_queue_wait`) and are rejected beyond it, rather than
  spawning unbounded processes.
- **Rate limiting** (`[[rate_limiting]]`): token bucket per RPC, e.g. to stop
  clone storms on `PostUploadPackWithSidechannel`.
- **Gate limits** (`gate_max_read` / `gate_max_write`): cap the RPCs git-gate
  issues; overflow returns an error instead of piling up processes.
- **Bounded process caches**: the cat-file cache has a fixed size and evicts idle
  processes, so long-running processes don't grow without limit.
- **cgroups** (`[cgroups]`, cgroup v2): repositories are hashed into a fixed
  number of buckets with memory / CPU limits, so one repo's heavy git work cannot
  starve the node.

Load therefore turns into queueing and back-pressure at the gRPC layer, not
into an unbounded number of git processes.

## Takeaway

git owns the data, Go owns the service. The bottleneck of a git server is git
itself and disk IO, not the language of the wrapper — which is also why
rewriting Gitaly in another language (e.g. Rust) would bring little performance
gain. To speed things up: find slow RPCs via Gitaly's Prometheus metrics, batch
and cache calls on the Rails side, enable the cat-file and pack-objects caches,
keep repository maintenance running (commit-graph, bitmaps), and upgrade git.
