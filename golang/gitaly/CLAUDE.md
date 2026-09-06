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
- `PilotMaxWrite`, `PilotMaxRead` — **GitSkiff-specific** global concurrency semaphores
- `Git.BinPath`, `Git.CatfileCacheSize`, `Git.SigningKey`, `Git.CommitAuthor` (default: `hm <noreply@gmail.com>`)
- `Storages` — name→path mappings
- `Cgroups` — per-repository memory/CPU isolation for git processes
- `PackObjectsCache`, `ArchiveCache` — streaming caches

### Dependency Injection

`service.Dependencies` (`internal/gitaly/service/dependencies.go`) is passed to every gRPC service at construction. It holds: Logger, Config, GitCmdFactory, CatfileCache, StorageLocator, HookManager, TransactionManager, ClientPool, BackchannelRegistry, HousekeepingManager, BackupSink, etc.

### Request Flow (Gitaly)

1. TOML config loaded → validate
2. All subsystems initialized (cgroups, git factory, catfile cache, hook manager, etc.)
3. `grpc.Server` built with ~15 interceptors (auth, pilot limiter, per-RPC concurrency, logging, cache invalidation, panic handler)
4. 16 gRPC services registered
5. On RPC: validate → create `localrepo.Repo` → use catfile/gitpipe → stream response

### Interceptor Chain Order (important)

Auth → Pilot limiter (GitSkiff) → Per-RPC concurrency limiters → OpenTracing → Maintenance guard → Cache invalidator → Panic handler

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

### Hook Architecture

`gitaly-hooks` binary is injected as `core.hooksPath`. It connects back to Gitaly via Unix socket and invokes `HookService` RPCs. The `reference-transaction` hook participates in distributed transaction voting when Praefect is in use.

## GitSkiff-Specific Changes

| Change | Detail |
|---|---|
| Install path | `PREFIX=/opt/gitskiff/gitaly` |
| Pilot limiter | `PilotMaxWrite`/`PilotMaxRead` global semaphores (not in upstream) |
| Default committer | `CommitterEmail = "noreply@gmail.com"`, `CommitterName = "hm"` |
| Archive cache | Enabled by default (`max_age = "12h"`) |
| GOPROXY | `https://goproxy.cn` in Makefile |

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

Build injects version via ldflags. Bundled Git versions: 2.47.2 and 2.50.0 (default).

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
- **Cgroups**: git subprocesses hashed to per-repository cgroups for resource isolation
- **Tableflip**: zero-downtime binary upgrades via SIGHUP + fd transfer

## Existing Documentation

- `doc/DESIGN.md` — original design rationale
- `doc/beginners_guide.md` — dev workflow and test patterns
- `doc/virtual_storage.md` — Praefect data model
- `doc/hooks.md` — hook architecture
- `doc/sidechannel.md` — Yamux sidechannel protocol
- `doc/object_pools.md` — fork deduplication design
- `doc/cgroups.md` — cgroup isolation configuration
- `doc/observability.md` — logging, Prometheus, Sentry
- `doc/design_ha.md` — high-availability design
- `proto/README.md` — protobuf conventions and RPC annotations
