# Gitaly HA with Praefect

Status: **investigated, not deployed.** No code changes are needed in Rails,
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
  interval is 5 minutes.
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
