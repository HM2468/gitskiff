# Gitaly (GitSkiff Fork) — CLAUDE.md

## Project Overview

**Gitaly** is a gRPC-based Git RPC server written in Go. It handles all Git operations for GitLab — every Git read and write routes through Gitaly instead of directly hitting disk. This fork is customized for the **GitSkiff** project.

- **Version**: 15.202504.1
- **Module path**: `gitskiff.dev/gitaly/v15`
- **Install path**: `/opt/gitskiff/gitaly` (vs upstream `/opt/gitlab/gitaly`)
- **Binaries**: `gitaly` (core server) and the helpers it spawns (`gitaly-hooks`, `gitaly-ssh`, `gitaly-gpg`, `gitaly-lfs-smudge`)

## Repository Layout

```
cmd/                    # Binary entry points (gitaly, gitaly-hooks, gitaly-ssh, ...)
proto/                  # Protobuf definitions + generated Go stubs (proto/go/gitalypb/)
internal/
  cli/gitaly/           # CLI entry logic
  git/                  # Core Git abstractions (CommandFactory, localrepo, catfile, gitpipe)
  gitaly/
    config/             # Config types and TOML loading
    hook/               # Hook manager
    server/             # gRPC server construction + interceptor chain
    service/            # All gRPC service handlers (one sub-package per service)
    service/setup/      # Service registration (register.go)
    storage/            # Locator and storage abstractions
    transaction/        # Transaction (voting) manager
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
| `hook` | Execute pre/post-receive hooks |
| `remote` | Fetch/push to remotes |

All registered in `internal/gitaly/service/setup/register.go`.

### Core Git Layer (`internal/git/`)

- **`gitcmd.CommandFactory`** — creates `git` subprocess executions; injected everywhere
- **`localrepo.Repo`** — high-level repository abstraction wrapping git commands
- **`catfile.Cache`** — pool of long-lived `git cat-file --batch` processes (keyed per repo+session)
- **`gitpipe`** — lazy pipeline framework: `revlist → ls-tree → catfile-info → catfile-object`
- **`housekeeping`** — maintenance (stale data cleanup, pack optimization)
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
4. 12 gRPC services registered (plus health and reflection)
5. On RPC: validate → create `localrepo.Repo` → use catfile/gitpipe → stream response

### Interceptor Chain Order (important)

Auth → Per-RPC concurrency limiters → Maintenance guard → Cache invalidator → Panic handler

### Protobuf Annotations

Every RPC proto method has `op_type`:
- `ACCESSOR` — read-only
- `MUTATOR` — writes (invalidates the disk cache)
- `MAINTENANCE` — maintenance

And `scope`: `REPOSITORY`, `STORAGE`, or `PARTITION`.

These are parsed by `internal/grpc/protoregistry` (cache invalidation, maintenance guard).

### No Praefect (removed)

GitSkiff removed Praefect (Gitaly Cluster) from this fork: `cmd/praefect`, `internal/praefect/`, `internal/cli/praefect/`, `cmd/gitaly-wrapper`, the `PraefectInfoService` proto and its Go / Ruby stubs, the Praefect PostgreSQL database, the test-suite Praefect proxy (`GITALY_TEST_WITH_PRAEFECT`) and the Rails `PraefectInfoService` client. A gitaly node is protected by RAID and backups and capacity grows by adding shards — see `docs/operations/deployment.md` "Scaling gitaly". Do not reintroduce Praefect without a new design.

What stays on purpose: the transaction-voting path (`internal/gitaly/transaction`, `internal/transaction/voting`, `internal/grpc/backchannel`, the `reference-transaction` hook in `gitaly-hooks`) is wired into every mutator; without a transaction in the request metadata it is a no-op. The proto `op_type` / `scope` annotations stay too: `internal/grpc/protoregistry` drives the cache invalidator and the maintenance guard with them. `internal/gitaly/storage` keeps the `@cluster/...` replica and pool path helpers: housekeeping's pool-path check (`storage.IsPoolRepository`) and the tests still use them.

The `gitaly-servers` gRPC metadata header (remote_storage) in `lib/gitaly/client.rb` is not Praefect: cross-storage RPCs (`fetch_internal`, `resolve_conflicts`, `user_rebase_remote`, ...) use it to reach another gitaly shard.

### Removed services and RPCs

Besides Praefect, GitSkiff removed every service and RPC that nothing called — not Rails, not the Go services, not gitaly itself over gRPC: the ObjectPool, Cleanup and InternalGitaly services (with `internal/git/objectpool`; there is no fork deduplication), `ReplicateRepository`, the maintenance RPCs `RepackIncremental` / `RepackFull` / `MidxRepack` / `WriteCommitGraph` / `PruneUnreachableObjects` / `PackRefs` (Rails calls `OptimizeRepository` and `GarbageCollect`; the housekeeping implementations stay), `GetSnapshot` / `SnapshotFetch` / `CreateRepositoryFromSnapshot`, `CreateRepositoryFromBundle`, `CreateFork` (GitSkiff has no repository forks), `FindLicense`, `GetObjectDirectorySize`, `SetSvnUuidToConfig`, `GetConfig`, `FindRefsByOID`, `ClockSynced`, `FindTag`, `RepositoryService.Cleanup`, the streaming `PackObjectsHook` (the hook calls `PackObjectsHookWithSidechannel`) and the deprecated `BackupCustomHooks` / `RestoreCustomHooks` aliases. Before removing another RPC, check all three caller kinds (grep the Ruby snake_case name with acronyms kept whole — `get_lfs_pointers`, `user_ff_branch` — and `gitalypb.New*Client` uses in gitaly).

**Kept on purpose — gitaly's built-in backup**: `internal/backup`, `BackupRepository` / `RestoreRepository` and the `[backup]` config. They work on the repository on disk (`backup.NewManagerLocal`); upstream's remote mode, which drove the same steps over gRPC for the `gitaly-backup` CLI, was removed together with the RPCs only it called (`CreateBundle`, `CreateBundleFromRefList`, `FetchBundle`, `GetCustomHooks` / `SetCustomHooks`, `ObjectFormat`, `UpdateReferences`). Rails drives the backups (`RepoBackups`, docs/operations/deployment.md "Scaling gitaly"); do not remove them as unused. GitSkiff adds `PruneRepositoryBackups` (`internal/backup/prune.go`): keep the chain of the latest full backup and delete every other backup of a repository, or delete them all; it checks the kept chain first and needs the pointer layout. Restoring from bundles also resets the refs to the latest step, so refs deleted between backups stay deleted.

**Backup storage — S3 through gocloud v0.51**: every sink (`s3://`, `gs://`, `azblob://`, `file://`) goes through gocloud.dev's blob drivers (`internal/backup/sink.go`); do not add a hand-written S3 client. Since v0.47 gocloud's s3blob uses AWS SDK v2 only and supports S3-compatible storages: MinIO is `s3://<bucket>?endpoint=http://minio:9000&use_path_style=true` (the endpoint needs its scheme — `disable_https` does not apply to a custom endpoint), AWS S3 is `s3://<bucket>?region=<region>`, a storage that rejects the SDK's default CRC32 checksums also takes `request_checksum_calculation=when_required`, and `prefix`, `ssetype` / `kmskeyid` and the other parameters are those of [s3blob's URLOpener](https://pkg.go.dev/gocloud.dev/blob/s3blob#URLOpener). Credentials come from the default AWS chain (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, shared files, web identity, instance roles). `internal/backup/sink_s3_test.go` runs these URL forms against a path-style fake S3 as a regression guard for gocloud upgrades. The gitaly image renders `[backup]` from `GITALY_BACKUP_URL` (and `GITALY_BACKUP_LAYOUT`, default `pointer`) in `docker/gitaly/entrypoint.sh`.

**No distributed tracing**: the LabKit OpenTracing integration (`labkit/tracing`, the gRPC tracing interceptors, the opentracing spans) was removed — GitSkiff never enabled it, and its opencensus Stackdriver exporter blocked gocloud upgrades. The correlation ID reaches spawned processes through `CORRELATION_ID` (`internal/helper/env/correlation.go`). Do not reintroduce `labkit/tracing`; if tracing is needed, add OpenTelemetry as upstream did.

Tests assume the git of the runtime image (Debian trixie, 2.47): Apple's git 2.54 exits 0 when `git gc` fails to pack refs, so two `GarbageCollect` tests fail on macOS. Run them on Linux (with `ruby`, `unzip` and `bzip2`) when in doubt. The seeded `_build/testrepos/gitlab-test.git` has `master` pinned by the Makefile; a checkout cloned before the pin needs the same `update-ref`.

Regenerating stubs after a proto change: `make proto` (Go) and `script/gitaly-generate-ruby-proto` (Ruby; its protoc is the pinned `grpc-tools` gem in the Gemfile's development group, so `bundle install` is the only setup). The protoc of the `grpc-tools` gem produces the same Go output as the pinned v3.19.6 apart from the version header.

### Hook Architecture

`gitaly-hooks` binary is injected as `core.hooksPath`. It connects back to Gitaly via Unix socket and invokes `HookService` RPCs. The `reference-transaction` hook casts transaction votes only when a request carries a transaction (none do without Praefect).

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
- **Backchannel**: Yamux multiplexing for server→client gRPC callbacks (transaction voting callbacks)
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
- `doc/hooks.md` — hook architecture
- `doc/sidechannel.md` — Yamux sidechannel protocol
- `doc/cgroups.md` — cgroup isolation configuration
- `doc/observability.md` — logging, Prometheus, Sentry
- `proto/README.md` — protobuf conventions and RPC annotations
