# Gitaly HA with Praefect

Status: **investigated, not deployed, and not needed for the single-host
docker compose stack** (see [When to use Praefect](#when-to-use-praefect)).
No code changes are needed in Rails,
git-gate or the hooks; what is missing is deployment: a Praefect config
template and entrypoint mode, compose services, and a migration path for
existing repositories (see [What is still to build](#what-is-still-to-build)).
The Praefect database is already created by `docker/postgres/init.sh`
(`PRAEFECT_DB_NAME`, default `gitskiff_praefect`).

Praefect is a gRPC proxy in front of a group of gitaly nodes (a *virtual
storage*). It replicates every repository to the nodes of the group, routes
mutators to the repository's primary (with transaction voting across the
replicas) and accessors to an up-to-date replica, and fails over per
repository. See also the Praefect section in `golang/gitaly/CLAUDE.md`.

## When to use Praefect

Praefect protects against the failure of **one server**. It is only worth
running when the gitaly nodes are on separate servers, in the same data
center.

| Deployment | Recommendation |
|---|---|
| Single server | One gitaly, RAID for the disks, regular backups. No Praefect |
| Several servers in one data center | Praefect, 3 gitaly nodes on 3 servers: automatic failover, rolling upgrades without downtime |
| Several data centers | Asynchronous backups or mirrors to the other site (disaster recovery). Do not stretch Praefect across sites |

**Single server.** Replicas on one machine buy almost nothing:

| Failure | Several replicas on one server | Simpler answer |
|---|---|---|
| One disk fails | Helps only if the replicas are on different disks | RAID 1/10, invisible to the application |
| The server goes down | No: every replica goes down with it | None |
| Accidental deletion or force-push | No: replicated to every replica | Backups |

The cost stays the same: a PostgreSQL database to run, a vote on every push,
three times the disk space and more moving parts.

**Several data centers.** Praefect writes are synchronous. A push completes
only when a quorum of nodes has voted, so nodes in another data center add
the cross-site round trip to every write. A flaky link between the sites
stalls or fails pushes. Disaster recovery across sites is done
asynchronously instead, so the primary site never waits for the other one:

- `gitaly-backup` to object storage in the other site (MinIO / S3 is already
  part of the stack);
- or a read-only mirror there, synced on a schedule.

(GitLab uses a separate product, Geo, for this, not Praefect.)

These combine: Praefect for high availability in the primary data center,
plus asynchronous backups to another site.

**The docker compose stack in this repository** runs every service on one
host (`docker/compose.yml`), which is the single-server case. Praefect brings
it no real protection, so **do not set it up there**. Keep one gitaly, put
`${DATA_DIR}/repositories` on RAID and back it up. If more space is needed,
add independent shards, `gitaly-2` and up (see the Scaling gitaly section in
`docker/readme.md`). Revisit Praefect only when gitaly moves to several
servers. That needs orchestration across hosts (one compose stack per host,
Swarm or Kubernetes) anyway.

## How replicas stay consistent

All of it is done by the `praefect` binary (`cmd/praefect`,
`internal/praefect/`); a gitaly node knows nothing about the other nodes.
Writes are kept in sync across replicas; eventual consistency is the fallback
for replicas that fall behind. Paths below are relative to `golang/gitaly/`.

1. **Writes: transaction voting** (`internal/praefect/coordinator.go`,
   `internal/praefect/transactions/`). Praefect sends a mutator RPC (push,
   branch creation, merge, ...) to the primary and every up-to-date secondary
   at the same time. Before git updates the refs on a node, the
   `reference-transaction` hook (`gitaly-hooks`) sends a hash of the planned
   ref changes back to Praefect over the backchannel as its vote. The update
   is committed only when a quorum (the primary plus a majority) votes the
   same; nodes that disagree are aborted. After a successful push the
   replicas have the same refs.
2. **Bookkeeping: generations**
   (`internal/praefect/datastore/repository_store.go`). PostgreSQL keeps one
   `(repository, storage, generation)` row per replica. A successful write
   increments the generation of the nodes that took part in it. A node that
   missed the write keeps its old generation and is *outdated*. This is why
   Praefect needs the database.
3. **Reads.** Accessors go only to replicas on the latest generation
   (`router_per_repository.go`), so clients never read stale data.
4. **Catch-up: replication jobs** (`internal/praefect/replicator.go`,
   `datastore/queue.go`, or `datastore/redis.go` with `[redis_queue]`). An
   outdated replica gets a replication job. The target gitaly runs
   `ReplicateRepository`, fetching from the source node with the address and
   token in the `gitaly-servers` metadata. Its generation is then set to the
   latest. This is the eventual-consistency step.
5. **Background repair:**

   | Component | Job |
   |---|---|
   | `reconciler/` | Every `[reconciliation]` interval (default 5 minutes), finds replicas behind the latest generation and schedules replication jobs for them, so a lost job does not leave a replica outdated forever |
   | `verifier.go` | Checks that the replicas recorded in the database exist on disk, and corrects the records if they don't |
   | `repocleaner/` | Finds repositories on disk the database does not know (orphans) |
   | `nodes/`, `health_checker.go` | Health checks, and per-repository failover: a new primary is elected from the up-to-date replicas |

Limit: if the primary accepts a write and loses its disk before any replica
has the new generation, no up-to-date replica is left. Praefect then marks
the repository unavailable rather than silently serving an older version.
Recovery means restoring from backup, or accepting the loss by hand
(`praefect dataloss` lists such repositories, `praefect accept-dataloss`
promotes an older replica). Praefect does not replace backups.

## How clients find a storage

Rails and git-gate only know storage **names**; the address is derived from
the name:

- Rails (`lib/gitaly_client.rb`, `GitalyClient.address`): outside tests it
  dials `tcp://<repo.storages>:<Settings.gitaly.port>` (9999); no address
  table is read.
- git-gate: Rails returns the repository's storage name as `address` in the
  `/api/internal/authorize/*` response; the gate dials `<address>:9999`
  (`proxy.GrpcAddress`).

So with HA:

- a repository's `storages` (and the entry in `new_namespace_list`) is the
  **virtual storage name**, e.g. `gitaly-ha-1`;
- the Praefect container's **hostname equals that virtual storage name**;
- Praefect listens on **`0.0.0.0:9999`**, not its default 2305
  (`config.praefect.toml.example`), or neither Rails nor the gates reach it.

The physical node names (`gitaly-1`, `gitaly-2`, ...) appear only in the
Praefect config. Rails and the gates never dial the nodes of a virtual storage
directly.

## Configuration

### Praefect

```toml
listen_addr = "0.0.0.0:9999"

[auth]
# Rails and the gates sign every RPC with this secret (v2 HMAC token)
token = "${GITSKIFF_INTERNAL_TOKEN}"

# Required: the repository store (generations, assignments, primaries) lives
# in PostgreSQL even when the replication queue is in Redis
[database]
host = "postgres14"
port = 5432
user = "postgres"
password = "..."
dbname = "gitskiff_praefect"      # PRAEFECT_DB_NAME
sslmode = "disable"
# Connect directly, not through a transaction-pooling pgbouncer: the read
# distribution cache relies on LISTEN/NOTIFY

[failover]
enabled = true
election_strategy = "per_repository"   # the default; needs the database

[[virtual_storage]]
name = "gitaly-ha-1"                   # = Praefect hostname = repos.storages
default_replication_factor = 3

[[virtual_storage.node]]
storage = "gitaly-1"                   # = [[storage]] name in that node's gitaly.toml
address = "tcp://gitaly-1:9999"
token = "${GITSKIFF_INTERNAL_TOKEN}"   # = that node's gitaly [auth] token
# gitaly-2, gitaly-3: same shape
```

Notes:

- `[redis_queue]` is a GitSkiff extension (`internal/cli/praefect/serve.go`)
  that keeps the replication event queue in Redis instead of PostgreSQL.
  The repository store still needs the database, so it does not remove the
  `[database]` requirement. Default: disabled.
- `[reconciliation]` schedules repairs of outdated replicas; the default
  interval is 5 minutes (see
  [How replicas stay consistent](#how-replicas-stay-consistent)).
- **Migrations are not run by `praefect serve`.** Run
  `praefect -config <file> sql-migrate` before the first start and after every
  upgrade. It is idempotent, so the entrypoint can run it on every start.
  `praefect -config <file> check` verifies the setup.
- Praefect itself is stateless: several instances can run behind the same
  hostname, all on the same database.

### Gitaly nodes

No HA settings in `gitaly.toml`. Each node keeps its own storage name
(`GITALY_STORAGE_NAME` = its hostname), its own repositories volume and the
same `[auth] token` (the internal token). Nodes must reach each other on 9999:
during replication the target node fetches from the source node, with the
address and token Praefect passes in the `gitaly-servers` metadata.

## What already works

| Concern | Behavior |
|---|---|
| On-disk layout | This fork's router keeps the relative path as the replica path (`internal/praefect/router_per_repository.go`), not `@cluster/...`, so every node has the same layout as a single gitaly |
| Hooks run once | gitaly runs pre-receive / update / post-receive only on the primary (`isPrimary` in `internal/gitaly/hook/`); secondaries neither call the Rails internal API nor enqueue Sidekiq jobs |
| post-receive dedup | Praefect rewrites the storage name to the physical node before proxying, so the hook's `APP_STORAGE_NAME` is e.g. `gitaly-2`. `Git::PostReceiveJob` checks `storage_name_primary?`, which compares it with the primary from Praefect's metadata (`PraefectInfoService#get_repository_metadata`): a second guard |
| Repository lookup in post-receive | Uses `GL_PWN` (namespace path from Rails), not the disk path |
| Transaction voting | The `reference-transaction` hook in `gitaly-hooks` votes over the backchannel on the existing connection; no configuration |
| Image | `gitskiff/gitaly` already ships the `praefect` binary (`docker/Dockerfile.gitaly`) |

## What is still to build

1. **Gitaly image.** `docker/gitaly/entrypoint.sh` only starts gitaly. Add a
   `praefect.toml.tmpl` and an entrypoint mode (e.g. `GITALY_ROLE=praefect`)
   that renders the config, runs `sql-migrate` and then
   `exec praefect -config ...`. `golang/gitaly/scripts/praefect-entrypoint.sh`
   is a legacy script (`/app` paths, cron + logrotate) and does not fit the
   image.
2. **Compose.**
   - `gitaly-2` and `gitaly-3` with their own volumes, `GITALY_STORAGE_NAME` =
     service name.
   - A Praefect service named after the virtual storage, depending on
     postgres and the nodes.
   - The database already exists (`PRAEFECT_DB_NAME`).
3. **New repositories on HA.** Add the virtual storage name to
   `new_namespace_list` (`Setting.new_namespace_list`). New namespaces are
   then placed there.
4. **Existing repositories.** Repositories already on `gitaly-1` do not
   become HA by themselves. Either:
   - keep them on direct gitaly and put only new namespaces on HA (both work
     side by side, since Rails dials each repository's own storage); or
   - add `gitaly-1` as a node of the virtual storage, register the
     repositories with `praefect track-repository` / `track-repositories`, and
     change their `storages` (repos and namespaces) to the virtual storage
     name.
5. **Docs.** The "Storage name = gitaly hostname" rule in `docker/readme.md`
   becomes "virtual storage name = Praefect hostname" for HA storages.

## Limitations

- **No RPC across virtual storages.** Praefect cannot resolve two different
  virtual storages in one request (`internal/praefect/coordinator.go`). Forks,
  cross-repository merges and remote rebases need the source and the target in
  the same storage; with standalone gitaly shards next to an HA storage, a
  fork between them fails.

## Leftovers (harmless, clean up later)

- `RepoGitRepository#ha_enabled?` (storage name ending in
  `praefect-pub-gitskiff`) has no callers; a legacy naming convention.
- The `grpc.praefect` block in `docker/git-gate/http-gate.yml.tmpl` is not
  read by the Go code; the gate always dials `<storage>:9999`.
