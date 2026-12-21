# Gitaly (GitSkiff Fork) — CLAUDE.md

## Project Overview

**Gitaly** is a gRPC-based Git RPC server written in Go. It handles all Git operations for GitLab — every Git read and write routes through Gitaly instead of directly hitting disk. This fork is customized for the **GitSkiff** project.

- **Version**: 15.202504.1
- **Module path**: `gitskiff.dev/gitaly/v15`
- **Install path**: `/opt/gitskiff/gitaly` (vs upstream `/opt/gitlab/gitaly`)
- **Two main binaries**: `gitaly` (core server) and `praefect` (HA reverse proxy)

## Repository Layout

```
cmd/                    # Binary entry points (gitaly, praefect, gitaly-hooks, gitaly-ssh, ...)
proto/                  # Protobuf definitions + generated Go stubs (proto/go/gitalypb/)
internal/
  cli/                  # CLI entry logic
  git/                  # Core Git abstractions (CommandFactory, localrepo, catfile, gitpipe)
  gitaly/
    config/             # Config types and TOML loading
    hook/               # Hook manager
    server/             # gRPC server construction + interceptor chain
    service/            # All gRPC service handlers (one sub-package per service)
    service/setup/      # Service registration (register.go)
    storage/            # Locator and storage abstractions
    transaction/        # Transaction (voting) manager
  praefect/             # HA reverse proxy logic + PostgreSQL datastore
  grpc/                 # gRPC infrastructure (backchannel, sidechannel, proxy, middleware)
  featureflag/          # Feature flag system (via gRPC metadata)
  structerr/            # Structured gRPC errors with typed metadata
  testhelper/           # Test utilities and test server helpers
auth/                   # Exported HMAC auth token package
client/                 # Exported gRPC client dial helpers
streamio/               # Exported stream I/O adapters
doc/                    # Design documents
```

## Key Concepts

### gRPC Services (all in `internal/gitaly/service/`)

| Service | Responsibility |
|---|---|
| `commit` | List/get commits, tree entries |
| `ref` | List/update/delete refs |
| `repository` | Repository CRUD, maintenance, archive |
| `operations` | High-level writes: merge, rebase, cherry-pick |
| `smarthttp` | Git smart HTTP (clone/push over HTTP) |
| `ssh` | Git SSH (upload-pack/receive-pack) |
| `blob` | Blob contents, list blobs |
| `diff` | Diffs between commits |
| `objectpool` | Object pool management (fork dedup via alternates) |
| `hook` | Execute pre/post-receive hooks |
| `remote` | Fetch/push to remotes |

All registered in `internal/gitaly/service/setup/register.go`.

### Core Git Layer (`internal/git/`)

- **`gitcmd.CommandFactory`** — creates `git` subprocess executions; injected everywhere
- **`localrepo.Repo`** — high-level repository abstraction wrapping git commands
- **`catfile.Cache`** — pool of long-lived `git cat-file --batch` processes (keyed per repo+session)
- **`gitpipe`** — lazy pipeline framework: `revlist → ls-tree → catfile-info → catfile-object`
- **`housekeeping`** — maintenance (stale data cleanup, pack optimization)
- **`objectpool`** — fork deduplication via Git alternates
- **`quarantine`** — object quarantine directory for push operations

### Key Types (`internal/git/`)

- `ObjectID` — typed string for SHA1/SHA256
- `ReferenceName` — fully qualified ref (`refs/heads/main`)
- `Revision` — any git revision specifier
- `Reference` — name + target + symbolic flag

### Configuration (`internal/gitaly/config/config.go`)

Key `Cfg` struct fields:
- `SocketPath`, `ListenAddr`, `TLSListenAddr`, `PrometheusListenAddr`
- `Git.BinPath`, `Git.CatfileCacheSize`, `Git.SigningKey`, `Git.CommitAuthor` (default: `hm <noreply@gmail.com>`)
- `Storages` — name→path mappings
- `Cgroups` — per-repository memory/CPU isolation for git processes
- `PackObjectsCache`, `ArchiveCache` — streaming caches

### Dependency Injection

`service.Dependencies` (`internal/gitaly/service/dependencies.go`) is passed to every gRPC service at construction. It holds: Logger, Config, GitCmdFactory, CatfileCache, StorageLocator, HookManager, TransactionManager, ClientPool, BackchannelRegistry, HousekeepingManager, BackupSink, etc.

### Request Flow (Gitaly)

1. TOML config loaded → validate
2. All subsystems initialized (cgroups, git factory, catfile cache, hook manager, etc.)
3. `grpc.Server` built with ~15 interceptors (auth, per-RPC concurrency, logging, cache invalidation, panic handler)
4. 16 gRPC services registered
5. On RPC: validate → create `localrepo.Repo` → use catfile/gitpipe → stream response

### Interceptor Chain Order (important)

Auth → Per-RPC concurrency limiters → OpenTracing → Maintenance guard → Cache invalidator → Panic handler

### Protobuf Annotations

Every RPC proto method has `op_type`:
- `ACCESSOR` — read-only, can route to any replica
- `MUTATOR` — must go to primary (triggers replication)
- `MAINTENANCE` — maintenance, not counted for replication

And `scope`: `REPOSITORY`, `STORAGE`, or `PARTITION`.

These drive Praefect's routing and replication logic (parsed by `internal/grpc/protoregistry`).

### Praefect (HA Proxy)

- Routes ACCESSOR RPCs to secondaries (read scaling), MUTATOR RPCs to primary
- Two-phase commit via `reference-transaction` hooks calling back to Praefect
- PostgreSQL datastore tracks repository generations and replication jobs
- Reconciler detects and schedules replication of inconsistent replicas

### Praefect Configuration & Deployment (IMPORTANT: used in production)

Praefect is **production-only** — local dev does not run it (`Procfile.dev` has no praefect entry; gitaly is reached directly). Never delete praefect/transaction/backchannel code because it looks unused locally.

**Gitaly-side touchpoints:**
- `scripts/praefect-entrypoint.sh` — Docker entrypoint, execs `/app/bin/praefect`
- `config.praefect.toml.example`, `logrotate.praefect` — config template & log rotation
- `internal/cli/praefect/`, `internal/praefect/` — binary logic (PostgreSQL datastore, replicator, coordinator, transactions)
- `internal/praefect/replicator.go` imports `service/repository`; `internal/praefect/delete_object_pool.go` imports `service/objectpool` + `internal/git/objectpool` — these service packages must stay for the praefect build
- Transaction voting: `internal/gitaly/transaction` (manager), `internal/transaction/voting`, `internal/grpc/backchannel` (Yamux transport), and `gitaly-hooks` (`reference-transaction` hook) are all load-bearing for HA consistency

**Rails-side touchpoints (context):**
- `ha_enabled?` / `storage_name_primary?` in `app/models/concerns/repo_git_repository.rb` — HA detected by storage name suffix `praefect-pub-gitskiff`
- `lib/gitaly_client/praefect_info_service.rb` — `repository_replicas`, `get_repository_metadata`
- `gitaly-servers` gRPC metadata header (remote_storage) in `lib/gitaly_client.rb` — used by cross-storage RPCs (`fetch_internal`, `create_fork`, `resolve_conflicts`, `user_rebase_remote`, ...)

**gate gateway touchpoints:**
- `docker/git-gate/http-gate.yml.tmpl` / `ssh-gate.yml.tmpl` (rendered by `docker/git-gate/entrypoint.sh`; the native copies are `golang/git-gate/config/<gate>.yml` and the `*.dev.yml.tmpl` beside it) still carry a `praefect:` block (`enabled`, `host`), but nothing reads it: git-gate has no Praefect routing (`internal/proxy/config.go` has no such field). The gate dials `<storage name>:<grpc.port>`, the storage the Rails authorization names (`GrpcAddress(result.Address, ...)` in both servers), so it reaches Praefect only when that name resolves to a Praefect host — the shipped templates leave the block disabled

### Hook Architecture

`gitaly-hooks` binary is injected as `core.hooksPath`. It connects back to Gitaly via Unix socket and invokes `HookService` RPCs. The `reference-transaction` hook participates in distributed transaction voting when Praefect is in use.

## GitSkiff-Specific Changes

| Change | Detail |
|---|---|
| Install path | `PREFIX=/opt/gitskiff/gitaly` |
| Default committer | `CommitterEmail = "noreply@gmail.com"`, `CommitterName = "hm"` |
| Archive cache | Enabled by default (`max_age = "12h"`) |
| GOPROXY | `https://goproxy.cn,https://proxy.golang.org,direct` in Makefile |

## Build & Test

Requires Go 1.26+ (minimum for all `golang/` projects; internal code style intentionally stays close to upstream for mergeability).

```bash
make build          # Build all binaries
make install        # Build + install to INSTALL_DEST_DIR
make test           # Run full test suite (gotestsum)
make lint           # Run golangci-lint
make proto          # Regenerate Go stubs from .proto files
make clean          # Remove _build/
```

Build injects version via ldflags. Bundled Git versions: 2.47.2 and 2.50.0 (default). Minimum supported git is 2.47.0 (`minimumVersion` in `internal/git/version.go`; upstream 15.x required 2.38.0).

Tests use real `git` binaries. Feature flags in tests: set `GITALY_TESTING_ENABLE_ALL_FEATURE_FLAGS=true` to enable all, or use `ContextWithExplicitFeatureFlags` to enforce explicit flag setting.

## Structured Errors

Use `structerr.NewXxx()` for all RPC errors. Carries: gRPC status code, error chain, metadata key-value pairs (logged but not sent to clients), and optional proto details.

## Feature Flags

Defined as structs in `internal/featureflag/ff_*.go`. Passed via gRPC metadata headers from GitLab Rails. A Prometheus counter tracks check counts.

## Notable Design Patterns

- **GitPipe**: lazy iterator pipelines for memory-efficient streaming of large Git result sets
- **Backchannel**: Yamux multiplexing for server→client gRPC callbacks (used by Praefect transaction voting)
- **Sidechannel**: high-bandwidth Yamux stream for bulk packfile data (`PostUploadPackWithSidechannel`)
- **Disk cache**: response cache for ACCESSOR RPCs, invalidated on MUTATOR RPCs
- **Tableflip**: zero-downtime binary upgrades via SIGHUP + fd transfer

## Cgroups (IMPORTANT: keep — enable in production; cgroup v2 only)

`internal/cgroups/` provides per-repository resource isolation for git subprocesses: each repository's relative path is hashed into one of `[cgroups.repositories.count]` cgroups, so a single repo's heavy git operations (giant `pack-objects`/`repack`) cannot starve the whole storage node. Usage stats (memory, CPU throttling, OOM kills) are exported to Prometheus via `metrics_enabled = true`. Linux-only (noop elsewhere).

**Gitskiff change: cgroup v1 support removed.** Production hosts are Ubuntu 24.04+ (cgroup v2 unified hierarchy, kernel ≥ 6.8), so the v1 handler (`v1_linux.go`), cgroup1 library usage, and the v1-only `UnderOOM` stat are gone. `newCgroupManagerWithMode` returns nil (falls back to NoopManager) on non-v2 hosts. The `github.com/containerd/cgroups/v3` dependency stays — its "v3" is the Go module major version; the `cgroup2/` subpackage is the v2 implementation we use.

- **Intentionally kept** even though currently disabled in configs — do not delete. It is the multi-tenant safety net for bare-metal/multi-repo production nodes.
- **Production config must enable it** (see `config.toml.example` for the full annotated block; current format uses `[cgroups.repositories]` — the old `[cgroups.count]`/`[cgroups.memory]`/`[cgroups.cpu]` keys are deprecated pre-15.0):
  ```toml
  [cgroups]
  mountpoint = "/sys/fs/cgroup"
  hierarchy_root = "gitaly"          # must be owned by the gitaly runtime user
  memory_bytes = 0                   # parent memory limit; 0 = unlimited
  cpu_shares = 1024                  # parent CPU shares; 1024 = full
  metrics_enabled = true

  [cgroups.repositories]
  count = 10                         # number of per-repo cgroup buckets
  max_cgroups_per_repo = 1           # raise for mono-repo imbalance
  memory_bytes = 4294967296          # per-bucket memory limit (4 GiB)
  cpu_shares = 512                   # per-bucket CPU shares
  ```
- Design doc: `doc/cgroups.md`. Docker: `docker/compose.yml` rails service sets `cgroup: host` so the container shares the host cgroup namespace; the `hierarchy_root` directory under the mountpoint must be pre-created and owned by the gitaly runtime user (uid 1000).

## Existing Documentation

- `doc/DESIGN.md` — original design rationale
- `doc/virtual_storage.md` — Praefect data model
- `doc/hooks.md` — hook architecture
- `doc/sidechannel.md` — Yamux sidechannel protocol
- `doc/object_pools.md` — fork deduplication design
- `doc/cgroups.md` — cgroup isolation configuration
- `doc/observability.md` — logging, Prometheus, Sentry
- `doc/design_ha.md` — high-availability design
- `proto/README.md` — protobuf conventions and RPC annotations
