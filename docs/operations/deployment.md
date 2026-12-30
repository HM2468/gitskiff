# Production Deployment (Docker)

GitSkiff ships as self-built Docker images (`docker/build.sh`) run by
`docker/compose.yml` plus `docker/compose.prod.yml`: one container per service, one host. This document is the
operations manual for that stack — topology, configuration, secrets, data,
build, upgrades. Local development is a different flow:
[development.md](development.md) for native development, or
[docker_development.md](docker_development.md) for the complete local container stack.

## Customer domains and the demo environment

GitSkiff is self-hosted software. Each customer configures the domain and
infrastructure for their own instance. **`gitskiff.com` is the project's demo
environment, not a required production domain or a central service that
customer instances must use.** Its appearance in configuration examples and
fallbacks does not provision DNS, certificates, or an endpoint for a customer.

| Environment | Hostname | Configuration owner |
| --- | --- | --- |
| Local development | `gitskiff.test` | Developer; loopback hosts entry, HTTP by default; optional mkcert HTTPS |
| Project demo | `gitskiff.com` | Demo operator; DNS and a suitable TLS certificate |
| Customer deployment | For example, `git.example.com` | Customer/operator; their domain, DNS, TLS, and network policy |

Here, **production means the deployment mode**, including the Docker runtime
and operational settings. It does not mean the project demo or any specific
domain. Examples use `git.example.com`; substitute the customer-owned name.
A private-network installation may use internal DNS and an enterprise CA,
provided all intended clients can resolve the name and trust the certificate.
There is no requirement to publish an internal instance to the Internet.

### Set the instance address

Copy `docker/config.example.yml` to `docker/config.yml`, then edit the existing
values under `x-config`. For an HTTPS instance, the site fragment is:

```yaml
x-config:
  site:
    host: &host git.example.com
    protocol: &protocol https
```

This is a fragment, not a replacement for the complete file. Keep the YAML
anchors and the service mappings below `x-config`. Use a hostname without a
scheme, path, or port in `site.host`. Start with standard external web ports
80/443; changing a Docker port mapping alone does not configure a different
canonical URL or a subpath installation.

The template passes these values as `GITSKIFF_HOST` and `GITSKIFF_PROTOCOL` to
Rails, git-gate, LFS, and MCP. They determine generated links, HTTP clone and
LFS URLs, OAuth issuer/resource URLs, the default ActionCable origin, and MCP's
public endpoint (`https://git.example.com/mcp`). Rails reads this pair in
exactly one place (`config/settings.rb`) and derives every URL from it, so no
other file needs the hostname. Outside compose, `GITSKIFF_HOST` also accepts an
optional `:port` suffix for non-standard ports; inside compose keep `site.host`
portless as above. Internal service addresses such as `http://rails:3000` and
`git-gate:8806` remain Docker-network addresses;
do not replace them with the customer's domain.

Configure `mail.from` and `mail.domain` for the customer's SMTP setup too;
their example values are not derived automatically from `site.host`. Set
`object_storage.public_endpoint` to an address clients can reach and trust,
because Git LFS clients open presigned object-storage URLs directly.

### DNS, TLS, and nginx ownership

1. Create an A/AAAA record in the customer's public or internal DNS pointing
   to the gateway, ingress, or load balancer. Publish only working IP families.
   Do not copy the developer's loopback hosts entry to customer machines.
2. Choose where TLS terminates. If it terminates on the bundled gateway, copy
   `docker/nginx/prod/tls.conf.example` to `tls.conf` in that directory and
   provide `certs/fullchain.pem` and `certs/privkey.pem` for the customer name.
   The operator owns issuance, renewal, and nginx reloads. Development mkcert
   certificates are not the default trust solution for customer installations.
3. If a customer reverse proxy terminates TLS, keep `site.protocol=https`
   because it describes the client-facing URL. Preserve the original Host,
   WebSocket upgrades, and Git/LFS/MCP streaming behavior. **The bundled
   `proxy_params` currently sets `X-Forwarded-Proto` from nginx's own `$scheme`.**
   An HTTPS edge forwarding HTTP to the gateway therefore needs an explicit,
   trusted-proxy/header configuration (without it Rails sees an `http` URL
   while the browser's `Origin` is `https`, and refuses every form); merely omitting the gateway TLS file
   does not make that deployment complete. Do not trust arbitrary client-sent
   forwarding headers.
4. Configure Git SSH separately from HTTP routing. Publish the chosen TCP
   port to ssh-gate; an HTTP-only reverse proxy cannot carry Git SSH. The
   example Compose configuration publishes SSH on 2222 and passes that value
   to Rails as `GITSKIFF_SSH_PORT` for advertised clone URLs. Keep those values
   aligned if customizing the service mappings. For port 2222, a URL has the form
   `ssh://git@git.example.com:2222/owner/repo.git`.

The nginx layout shares protocol routes while separating environment-specific
upstreams and certificates:

| Path | Responsibility |
| --- | --- |
| `docker/nginx/nginx.conf`, `proxy_params`, `conf.d/`, `stream.d/` | Shared HTTP/Git/LFS/MCP/WebSocket routes and SSH forwarding |
| `docker/nginx/dev/` | Host processes via `host.docker.internal`; HTTP by default, optional mkcert HTTPS |
| `docker/nginx/prod/` | Compose service upstreams and operator-provided customer or demo certificate |

Native development mounts `nginx/dev/` at `/etc/nginx/env`; production mounts
`nginx/prod/`. Native dev only loads TLS after copying `dev/tls.conf.example`
to `dev/tls.conf` and generating certificates ([Local HTTPS](development.md#local-https)).
Full Docker dev mounts only the container upstream files there,
without the production TLS file (HTTP by default). The current
shared vhost uses `server_name _` as a catch-all: it does not hardcode
`gitskiff.com`, enforce the customer's hostname, or redirect HTTP to HTTPS.
If hostname restrictions, HTTP redirects, or HSTS are required, configure
them at the deployment's ingress/gateway for that instance. Do not hardcode
the demo domain into shared routes. This is one canonical hostname per
instance; the configuration is not a promise of multi-domain tenancy.

### Verify a customer installation or domain change

Check browser sign-in, ActionCable updates, generated email links, Git HTTP
and SSH clone/push, LFS uploads/downloads, and MCP OAuth discovery/authorization
using the customer's address. Generated links must not point to
`gitskiff.com`, `gitskiff.test`, or internal Docker service names unless those
are intentionally the endpoint being deployed.

For an existing instance, change DNS/TLS and the canonical site configuration
together, then recreate affected services so their environment/generated
configurations use the new address. Reload nginx after validating its config.
Update Git remotes, external webhook/callback registrations, and MCP client
URLs. Users must sign in on the new origin and reauthorize resource-bound MCP
tokens. Explicitly overridden origins, application host lists, or mounted
service configurations need review too; they do not follow the new address
automatically.

## Production topology

One container per service. Stateless services scale by adding replicas;
Gitaly scales by adding storage nodes (shards).

The diagram includes external infrastructure dependencies. The application
containers are defined in the shared file; the PostgreSQL/Redis/MinIO rows
below describe optional bundled equivalents, not production defaults.

```mermaid
flowchart LR
    client["Browser / API / git / git-lfs / MCP clients"]

    subgraph edge["Edge"]
        nginx["nginx<br/>:80 / :443, SSH :22 (stream)"]
    end

    subgraph app["Application"]
        rails["rails<br/>Puma :3000 + Sidekiq"]
        gate["git-gate<br/>http-gate :8806, ssh-gate :2222"]
        lfsd["lfsd :3356"]
        mcp["mcp :3005"]
    end

    subgraph git["Git storage"]
        gitaly1["gitaly-1 :9999<br/>git + git-hook"]
        gitalyN["gitaly-N :9999<br/>git + git-hook"]
    end

    subgraph data["Data"]
        pg[("postgres")]
        redis[("redis")]
        minio[("minio")]
    end

    client --> nginx
    nginx -- "/, /cable" --> rails
    nginx -- "git smart HTTP, info/lfs/, SSH" --> gate
    nginx -- "/mcp" --> mcp

    gate -- "authorize" --> rails
    gate -- "signed LFS" --> lfsd
    mcp -- "/api/v2" --> rails
    rails -- "gRPC" --> gitaly1
    rails -- "gRPC" --> gitalyN
    gate -- "gRPC" --> gitaly1
    gate -- "gRPC" --> gitalyN
    gitaly1 -- "hooks: push policies" --> rails
    gitaly1 -- "signed post_receive" --> rails

    rails --> pg
    rails --> redis
    rails --> minio
    lfsd --> pg
    lfsd --> minio
```

| Container | Image | Processes | State | Scaling |
|---|---|---|---|---|
| `gateway` | `gitskiff/gateway` | nginx (HTTP + SSH stream), serving the frontend assets baked into the image | none | single entry point |
| `rails` | `gitskiff/rails` | Puma + Sidekiq | none (files in MinIO, archive cache in `tmp/`) | replicas; when traffic grows, run Sidekiq as its own container from the same image |
| `git-gate` | `gitskiff/git-gate` | `http-gate`, `ssh-gate` | SSH host keys (volume) | replicas |
| `gitaly-<n>` | `gitskiff/gitaly` | `gitaly`, with `git-hook` as its custom hooks | repositories (volume) | add storage nodes, see [Scaling gitaly](#scaling-gitaly) |
| `lfsd` | `gitskiff/lfsd` | `lfsd` | none with the S3 backend | replicas |
| `mcp` | `gitskiff/mcp` | `gitskiff-mcp` | none | replicas |
| `postgres` | `postgres:18-alpine` | PostgreSQL (Rails and git-lfs databases) | data volume | managed database / replicas |
| `redis` | `redis:alpine` | Redis (cache, Sidekiq queues, gate auth cache) | AOF volume | single |
| `minio` | `minio/minio` | S3-compatible object storage | data volume | drop it when using AWS S3 or another S3 service |

Mailpit is defined only in `compose.dev.yml`. Customer deployments use a real
SMTP relay (`mail` in `config.yml`). PostgreSQL, Redis, and object storage are
customer-managed by default; optional containers require `compose.infra.yml`.

## Placement rules

- **git-hook runs inside the gitaly container.** The hooks are executed by the
  `git receive-pack` processes gitaly spawns, so they are installed in the
  gitaly image (`[hooks] custom_hooks_dir`), not in a container of their own.
  They call the Rails internal API (`GITSKIFF_RAILS_URL=http://rails:3000`)
  and Redis (post-receive jobs).
- **git lives in the gitaly container.** Gitaly is the only component that runs
  git against repositories (`[git] bin_path`). Rails reaches repositories only
  through gitaly gRPC and does not mount the repositories volume.
- **Gitaly gRPC is HMAC-authenticated with the internal token.** gitaly's
  `[auth] token` is rendered from `GITSKIFF_INTERNAL_TOKEN`; Rails and git-gate
  sign every RPC with the same secret (`v2` token: HMAC-SHA256 over a
  timestamp, valid for 30 seconds). There is no separate gitaly token — give
  every gitaly, git-gate and rails container the same `GITSKIFF_INTERNAL_TOKEN`.
- **Storage name = gitaly hostname.** Rails returns the storage name as the
  address in authorize responses and git-gate dials `<storage-name>:9999`, so
  name each gitaly service after its storage (service `gitaly-1`, storage
  `gitaly-1`).
- **gitaly needs the host cgroup namespace for cgroups.** When `[cgroups]` is
  enabled, run the gitaly container with `cgroup: host` (set on `gitaly-1` in
  `compose.yml`) and pre-create `hierarchy_root` owned by uid 1000.
- **SSH host keys are persistent.** Mount the `ssh-gate` host keys from a
  host directory (`${DATA_DIR}/gate-keys` in compose) and share the same keys
  across git-gate replicas, or clients see a host key change.

## Maintenance schedule

Times are stored and shown in UTC whatever the host's zone, but background
maintenance should run while your users are away. Set both under
`x-config.schedule` in `config.yml`:

- `cron_time_zone` (`GITSKIFF_CRON_TIME_ZONE`): the IANA zone the daily and
  weekly jobs are scheduled in (cleanups from 03:00), and the default zone of
  the repository backup window. Unset means UTC; a misspelled name stops
  Rails at boot. Setting `TZ` on the image does nothing: Rails always runs in
  UTC.
- `gitaly_maintenance_start_hour` (`GITALY_MAINTENANCE_START_HOUR`): the
  hour, in `cron_time_zone`, of gitaly's daily repository maintenance. Unset
  means midnight, which ends before the backup window and the cleanups. Set
  both variables on every gitaly service.

Restart the containers after a change.

## Scaling gitaly

Gitaly is stateful: each node owns the repositories on its own disk. Extra
replicas of one node behind a load balancer do not work, and sharing one
repositories volume across nodes (NFS) is not supported. Gitskiff runs no
repository replication: a node is protected by its disks and its backups,
and capacity grows by adding nodes. Why this model, and what it was weighed
against: [repository_ha.md](../git/repository_ha.md).

- **One node first.** A single gitaly serves a small or medium team; give it
  fast local disks and raise CPU and memory before adding nodes
  ([hardware requirements](hardware.md)).
- **Disk failure: RAID.** Put `${DATA_DIR}/repositories` on RAID 1/10 (or a
  mirrored ZFS pool). A failed disk is then invisible to the application.
- **Server loss, deletion, force-push: backups.** Copy the repositories
  directory to another machine or object storage on a schedule, from a
  filesystem snapshot (ZFS, LVM, Btrfs) so every repository is copied in a
  consistent state; without snapshots, stop `gitaly-1` for the copy. Back it
  up together with the databases and `secrets/` ([Persistent
  data](#persistent-data)), and rehearse a restore onto a second host. The
  restore target is a warm standby: point the stack at it and start it when
  the primary host is lost (the recovery point is the last backup).
- **Per-repository backups: gitaly server-side backups.** Set
  `repository_backup.url` / `access_key` in `config.yml` and
  `GITALY_BACKUP_SECRET_KEY` in `.env` to a bucket on another machine or
  cloud storage, then switch on *Admin > System settings > Repository backup*
  and check its `time_zone` (defaults to the [maintenance
  schedule](#maintenance-schedule)'s). Backups run only in the
  nightly window (01:00–06:00 local time by default) and only for
  repositories pushed to since their last backup: the full-backup day
  (Sunday) takes full backups and keeps only that chain, the other days take
  increments. Run `bin/rails gitaly:backup:mark_all` once when enabling them
  on an existing instance, so the first night takes a full backup of every
  repository. Never put an expiry rule on the bucket: deleting single files
  breaks a chain. These backups hold Git data only (refs, objects, HEAD,
  custom hooks) and complement the snapshot above; restore one repository
  with `bin/rails gitaly:restore[namespace/repo]`, all with
  `bin/rails gitaly:restore`. An admin can also back up or restore one
  repository on *Admin > Repositories*. After a disaster: restore PostgreSQL,
  `secrets/` and the object storage first, start gitaly on an empty
  repositories volume with the same `repository_backup.url`, then run
  `bin/rails gitaly:restore`. Repositories and the database are not taken
  at the same moment: take the nightly database dump after the backup
  window.
- **Capacity: add shards.** Start a new `gitaly-<n>` container with its own
  repositories volume, `GITALY_STORAGE_NAME` = its hostname and its own entry
  in `config.yml` (copy the `gitaly-1` one). Add it to the
  storages new namespaces are placed on, at runtime from a Rails console:
  `Setting.set_new_namespace_route(%w[gitaly-1 gitaly-2])`. A namespace's
  repos stay on the storage picked when the namespace was created
  (`repos.storages`); existing repos are not moved. Each shard is protected
  like the first one: its own RAID and backups.

## Compose

The files separate shared application wiring from environment policy:

| File | Purpose |
| --- | --- |
| `compose.yml` | Shared gateway, Rails/Sidekiq, Gitaly, Git gates, LFS, MCP, generated secrets, and asset volume |
| `compose.dev.yml` | Complete local container stack, including PostgreSQL, Redis, MinIO/bucket initialization, and Mailpit; no native processes required |
| `compose.prod.yml` | Customer settings, release image tags, restart/logging policy, production nginx environment; no database or Mailpit services |
| `compose.infra.yml` | Explicitly optional PostgreSQL/Redis/MinIO containers for small or demo deployments; never includes Mailpit |
| `compose.sh` | Selects base + dev or base + prod, from any working directory |
| `config.yml` (ignored) | Customer settings, copied from `config.example.yml`; loaded by prod only |
| `.env` (ignored) | Production passwords, release revision, and absolute `DATA_DIR`, copied from `.env.example.prod` |
| `.env.dev` (optional, ignored) | Isolated Docker dev data/settings; never read by prod |
| `${DATA_DIR}/secrets/` | Generated internal secrets, see [Secrets](#secrets) |

The complete local Docker workflow is documented in
[docker_development.md](docker_development.md). It is separate from `bin/dev`.
Docker dev uses `:dev` images built by `build-dev.sh`; production uses
immutable release revision tags built by `build.sh`. The customer template
contains example external hosts; replace all of them before deployment.

From `docker/`, prepare operator settings and credentials:

```bash
cp config.example.yml config.yml
cp .env.example.prod .env
chmod 600 .env
# Edit customer hosts, protocol, ports, storage and SMTP in config.yml.
# Set DATA_DIR, GITSKIFF_REVISION, DB_PASSWORD, S3_SECRET_KEY and other credentials in .env.
./build.sh
./compose.sh prod config --quiet
./compose.sh prod up -d
```

The wrapper explicitly loads `docker/.env` for prod and optional
`docker/.env.dev` for dev; neither mode loads the root native-development
`.env`. Settings in the shell still override an env file. Compose file
selection does not depend on `COMPOSE_FILE` or `COMPOSE_PROFILES`.
The equivalent production command, from `docker/`, is:

```bash
docker compose --env-file .env -f compose.yml -f compose.prod.yml up -d
```

Always use both files, including for `config`, `logs`, `exec`, `down`, and
upgrades. Running `compose.yml` alone is not a supported deployment. The
default stack has only the application services and `init-secrets`; only
gateway HTTP/HTTPS/SSH ports are published. Rails, databases, cache, storage
consoles, and mail UI are not published by production defaults.

Each production application service `extends` its settings from `config.yml`.
Edit the values under `x-config`; preserve the service mappings and anchors.
The wrapper does not alter any operator env/settings files. Internal secrets
are generated separately, and passwords must not go into `config.yml`.
Avoid printing resolved configuration containing real passwords to shared
logs; `config --quiet` validates without displaying it.

Upgrade with `./build.sh` on the new main and `./compose.sh prod up -d`.
Roll back by selecting a previously built `GITSKIFF_REVISION` in `.env`
and recreating affected services. Compare new `config.example.yml` settings
with the existing operator file after upgrades.

### External services by default

- **PostgreSQL:** configure a reachable PostgreSQL 18+ host/user and suitable
  `sslmode` in `config.yml`; the password stays in `.env`. Create the empty
  Rails and LFS databases, owned by the configured user. Rails applies its
  migrations on operator-started container boot; LFS migrates its own tables.
  Agents must not start containers as a way to validate this configuration.
  Size `sizing.db_pool` against the server's connection budget.
- **Redis:** configure a reachable Redis host/port, plus optional password.
  Rails uses database 0 and LFS database 1.
- **Object storage:** configure S3-compatible storage and credentials. The
  client-facing endpoint must be reachable by Git LFS clients; provision the
  configured buckets and policies before use.
- **SMTP:** configure the customer's relay and sender domain. Production has
  no Mailpit service, even if a legacy env file enables a `mailpit` profile.

### Optional container infrastructure

For a demo or small installation, explicitly add the infrastructure file
and enable only the required profiles:

```bash
# From docker/: container PostgreSQL, customer-managed cache/storage/SMTP.
./compose.sh prod --infra --profile postgres up -d

# Container PostgreSQL, Redis and MinIO; still requires a real SMTP relay.
./compose.sh prod --infra --profile postgres --profile redis --profile minio up -d
```

For enabled services, set `database.host=postgres18` and `sslmode=disable`,
`redis.host=redis`, or `object_storage.endpoint=http://minio:9000` as
appropriate in `config.yml`. Match the storage access key to MinIO's
configured user, and provide a reachable public storage endpoint. Optional
infrastructure publishes no host ports; use an explicit override or a
customer ingress if clients need storage access. The production MinIO
buckets/policies still need operator provisioning.

These services store data under `DATA_DIR`; PostgreSQL's initialization
script creates empty databases only on first boot. Reuse the same files
and profile arguments for subsequent operations. Legacy
`COMPOSE_PROFILES=postgres,redis,minio,mailpit` cannot load infrastructure
without `--infra`; remove obsolete profile entries when updating the
operator env file.

The bundled database uses PostgreSQL 18. Its bind mount is
`${DATA_DIR}/postgres18:/var/lib/postgresql`, with database files in
`18/docker` inside that directory. Existing PG 14 deployments must back up
and migrate all databases (Rails and LFS) with dump/restore or
`pg_upgrade` before switching over. Stop application writes during the final
backup and restore, update `config.yml`'s service name and `database.host`
from `postgres14` to `postgres18`, and restore into the new PG 18 instance.
Keep the old `postgres14` directory until the restored data is verified;
renaming it does not upgrade the database files.

### Upgrade an existing all-in-one Compose deployment

Back up databases, repositories, object storage, SSH keys, and generated
secrets first. Preserve `DATA_DIR`, credentials, and the existing Compose
project name (`COMPOSE_PROJECT_NAME` or `-p`) so volumes are not replaced.
The new files use project-scoped container/network names; use service-based
`compose.sh ... exec/logs` rather than hardcoded container names.

Choose either external infrastructure (migrate and verify the data first)
or explicitly keep the matching `--infra` profiles. Do not use
`--remove-orphans` until the old database/storage containers are no longer
needed. The `assets_public` volume of older versions is no longer used
(the gateway image carries the assets); remove it after the upgrade with
`docker volume rm <project>_assets_public`.
The obsolete Mailpit service is not a production mail relay; configure SMTP
before removing it.

Compare the existing `config.yml` with the new template, including the Rails
`GITSKIFF_SSH_PORT: *ssh_port` mapping. Old operator files do not gain new
environment mappings automatically.

#### LFS links keyed by repository id (this release)

lfsd used to key its object links by the `owner/repo` path, so a renamed
team or repository orphaned its LFS objects. They are keyed by the gitskiff
repository id now: the rails, git-gate and lfsd images of one build share
`GITSKIFF_REVISION` and must be shipped together (an old gate forwards
without the id in the signed path and the new lfsd answers `404`). lfsd
prepares its table at startup and logs a reminder; nothing else happens by
itself. Once the stack is up, run the backfill once in the Rails container:

```bash
docker/compose.sh prod exec -e DRY_RUN=1 rails bin/rails lfsd:backfill  # prints the plan, changes nothing
docker/compose.sh prod exec rails bin/rails lfsd:backfill               # moves every name that still resolves to a repository
docker/compose.sh prod exec -e LFS_BACKFILL_MAP=old-team/repo=<repos.id> rails bin/rails lfsd:backfill  # names a rename left unresolvable
docker/compose.sh prod exec -e FINALIZE=1 rails bin/rails lfsd:backfill # drops the legacy column
```

The task is idempotent and reports repository ids that no longer exist
(`PRUNE=1` removes their links); a fresh installation has nothing to migrate.
Until `FINALIZE=1` succeeded, lfsd logs the reminder at every start.

### Persistent data

Every persistent mount is a bind mount of a directory under `DATA_DIR`. There
is no default, so the data never ends up inside the checkout by accident
(where `git clean -fdx` would delete it). Back up `DATA_DIR`, `secrets/`
included: without it the encrypted columns cannot be read.

| Directory | Service | Content |
|---|---|---|
| `repositories/` | gitaly-1 | Git repositories |
| `minio/` | minio | Object storage: attachments, LFS objects, avatars, images |
| `postgres18/` | postgres18 | Rails and git-lfs databases (bundled PostgreSQL only) |
| `redis/` | redis | AOF: Sidekiq queues, runtime settings (`new_namespace_list`) |
| `secrets/` | init-secrets | Generated internal secrets, see [Secrets](#secrets) |
| `gate-keys/` | git-gate | SSH host key |
| `logs/` | rails | Application log files, see below |
| `mailpit/` (legacy) | Old bundled Mailpit | Retain until old mail is no longer needed; not used by production |

Docker creates a missing directory owned by root. rails, gitaly and git-gate
run as the git user (uid 1000), so `init-secrets` hands `logs/`,
`repositories/` and `gate-keys/` to uid 1000 on every start (the directory
itself, not its contents); the postgres, redis and minio images handle their
own.

The Rails request log goes to stdout (`compose.sh prod logs rails`). The
application's own loggers write files instead, kept in `logs/`:
`danger_operation.log` (the audit trail of deletions, transfers, tokens and
OAuth applications), `app.log` and the other `Gitskiff::Logger` files.
Nothing rotates them; add them to the host's logrotate with `copytruncate`.

To keep a directory on another disk (e.g. the repositories on a large
volume), mount that disk at the directory on the host (`/etc/fstab`); the
compose file stays unchanged.

There are no named volumes: the frontend assets live in the gateway image.

Production publishes only the gateway ports configured in `config.yml`
(default HTTP 80, HTTPS 443, and Git SSH 2222). Direct Rails/database/storage
console ports require an explicit operator override.

The gateway runs the same nginx config as local development (`nginx/`); only
the env directory mounted at `/etc/nginx/env` differs: `nginx/prod/` holds the
compose upstreams (`rails:3000`, `git-gate:8806` / `:2222`, `lfsd:3356`,
`mcp:3005`, re-resolved through Docker DNS, so the gateway starts before them).
The vhost is the default server for any host name, including customer domains;
see [Customer domains and the demo environment](#customer-domains-and-the-demo-environment)
for DNS, canonical URLs, and reverse-proxy requirements. Port 443 only answers once
TLS is enabled: copy `nginx/prod/tls.conf.example` to `tls.conf` and put the
certificate in `nginx/prod/certs/` (both git-ignored); skip this when TLS
terminates in front of the host, with forwarding headers configured as described
above.

`nginx/prod/error_pages.conf` makes the gateway answer 5xx of web pages itself:
a Rails 500 and an unreachable Rails (502 / 503 / 504) get the static pages of
the gateway image in the user's language (the `locale` cookie Rails keeps,
else the browser's), so they show even while the
database or Redis is down. 4xx and everything under `/api/` pass through from
Rails. See [docker/frontend-assets.md](../../docker/frontend-assets.md#6-error-pages).

**Upgrading from the single-container layout:**

- Repos and namespaces created before the split have storage `127.0.0.1`,
  which now points at the rails container itself. Change them to `gitaly-1`
  (the `storages` / address columns),
  and reset the new-namespace list if it was edited at runtime
  (`Setting.new_namespace_list`, kept in Redis). New namespaces default to
  `GITALY_STORAGE_NAME` (`gitaly-1`).
- `postgres/init.sh` (creates the `DB_NAME` and `LFS_DB_NAME` databases)
  runs automatically only on an empty data directory. It is idempotent, so on
  an existing one run it by hand to add a missing database:
  `./compose.sh prod --infra --profile postgres exec postgres18 /docker-entrypoint-initdb.d/init.sh`
- `docker/golang/` is no longer used.
- `compose.override.yml` is gone: the settings moved to `config.yml`, the
  passwords to `.env` (old `x-config`: url → `site.host` / `site.protocol`,
  db_password → `DB_PASSWORD`, s3 keys → `object_storage.access_key` /
  `S3_SECRET_KEY`, SMTP, sizing). Delete the old file: compose would still
  merge it.
- The internal token and `secret_key_base` are no longer configured. Before
  the first start, write the current values into `${DATA_DIR}/secrets/`
  (`internal_token`, `secret_key_base`, no trailing newline) so nobody is
  signed out; init-secrets keeps existing files.
- `DATA_DIR` no longer defaults to `../data`: set it in `docker/.env` to the
  directory that holds the data (the old default was `<checkout>/data`). The
  SSH host key moved from the `gate_keys` volume to `${DATA_DIR}/gate-keys`;
  copy it over before the first start, or clients see a host key change:
  `docker run --rm -v <project>_gate_keys:/from -v "$DATA_DIR/gate-keys":/to alpine cp -a /from/. /to/`

### Secrets

Two kinds of credentials are handled differently.

**Generated: the internal secrets.** The one-shot `init-secrets` service
(`secrets/init.sh`) runs before every other service and writes the missing
ones to `${DATA_DIR}/secrets/` (directory 0700, files 0400, owned by
uid 1000). They appear in no configuration file and compose passes none of
them:

| File | Variable | Used by |
|---|---|---|
| `internal_token` | `GITSKIFF_INTERNAL_TOKEN` | rails, gitaly, git-gate, lfsd, mcp (internal API HMAC, gitaly gRPC auth) |
| `secret_key_base` | `SECRET_KEY_BASE` | rails (sessions, signed / encrypted cookies) |
| `active_record_encryption_{primary_key,deterministic_key,key_derivation_salt}` | `ACTIVE_RECORD_ENCRYPTION_*` | rails (encrypted columns: web hook URLs, secrets and headers) |
| `ssh_gate_status_token` | `SSH_GATE_STATUS_TOKEN` | git-gate (ssh-gate `status` command) |

- Existing files are never rewritten, so the values survive restarts,
  `./compose.sh prod down` and image upgrades.
- The services mount the directory read-only. Rails loads the files through
  `rails/secrets.rb` (via `RUBYOPT`, so
  `./compose.sh prod exec rails bin/rails console` sees them too), the Go images
  in their entrypoints. A variable set in the container environment (outside
  this compose stack) wins over the file.
- Rotate the internal token or `secret_key_base` by deleting its file and
  recreating the stack (`./compose.sh prod up -d --force-recreate`); a new
  `secret_key_base` signs everyone out. **Never rotate the encryption keys**
  this way: the encrypted columns could no longer be read.

Why generate them:

- **A default anyone can read is no secret.** A value shipped in a committed
  template stays in place on most installs, because nothing breaks when it is
  left alone. With the template's internal token anyone could sign
  internal-API calls and gitaly RPCs (read or write any repository); with
  its `SECRET_KEY_BASE` they could forge session cookies and log in as any
  user.
- **Nobody needs to know them.** They are machine-to-machine: no operator
  types them anywhere. Generating them costs nothing operationally.
- **Generated once, not on every start.** All services must share the same
  internal token, a changing `SECRET_KEY_BASE` would invalidate every session
  on each restart, and the encryption keys must decrypt what was stored
  before, so the values are persisted under `DATA_DIR` rather than kept in
  memory.

**Configured: database, Redis, S3 and SMTP credentials.** The user names
(`config.yml`) and passwords (`.env`) stay explicit values (template
defaults `postgres` / `minioadmin`; change them before the first start).
They are operational credentials: operators use them for `psql`, backups and
restores, the MinIO console, and external tools, and the bundled postgres
and MinIO only apply them on their first start, so a value that appears on
its own would have to be looked up and then kept in sync by hand.

## Pull docker images

The commands below cover production/build images. Optional infrastructure and
Docker dev images are pulled when their services are explicitly started.

```bash
docker pull ruby:4.0.10-slim-trixie
docker pull debian:trixie-slim
docker pull nginx:alpine
```

## Build docker images

| Dockerfile | Images | Contents |
|---|---|---|
| `Dockerfile.rails` | `gitskiff/rails`, `gitskiff/gateway` | target `rails`: Rails app + Sidekiq on `ruby:4.0.10-slim-trixie`, no git (repositories only through gitaly gRPC); target `gateway`: `nginx:alpine` plus the same build's precompiled, precompressed frontend assets. Built together (bake group `web`) |
| `Dockerfile.gitaly` | `gitskiff/gitaly` | gitaly and the helpers it spawns (gitaly-hooks / -ssh / -gpg / -lfs-smudge), git and git-hook (built here because both need git), on `debian:trixie-slim` |
| `Dockerfile.golang` | `gitskiff/git-gate`, `gitskiff/lfsd`, `gitskiff/mcp` | one target per service, static binaries on `debian:trixie-slim` |
| `Dockerfile.go-base` | `gitskiff/go-base` | build stage only: the Go toolchain both Go Dockerfiles start `FROM` |

Every image is tagged with the first 7 hex digits of the last commit on main
(`gitskiff/rails:1a2b3c4`), the same value the images report as their
revision; there is no `latest`. Build from a checkout of main, so the tag
names the code inside. `docker-bake.hcl` rejects a missing or malformed
`GITSKIFF_REVISION`.

`build.sh` builds them with `docker-bake.hcl`, all in parallel from the repo
root (the Go projects compile in parallel inside each Dockerfile as well):

```bash
docker/build.sh            # everything
docker/build.sh go         # subsets: rails | gitaly | go (git-gate, lfsd, mcp) | a single service
docker/compose.sh prod up -d
```

- It reads the version from git (`git rev-parse --short=7 main`) and refuses
  to build unless `HEAD` is main and the working tree is clean: bake builds
  the working tree, so anything else would not match the tag.
- Once all five images (rails, gitaly, git-gate, lfsd, mcp) exist at that
  version, it writes `GITSKIFF_REVISION` into `docker/.env`. After a subset
  build that leaves another image without the tag, `.env` keeps the version
  compose runs now.
- git is read only at build time. compose takes the version from `.env`, so
  the running version changes only with a complete build or a hand edit of
  `.env` (rollback), not with a `git pull`; a deploy host without a checkout
  just sets it in `.env`.

Without the script: `GITSKIFF_REVISION=$(git rev-parse --short=7 main) docker
buildx bake -f docker/docker-bake.hcl --load [targets]`, then set the value in
`.env` yourself. Remove old versions with
`docker rmi gitskiff/<image>:<revision>`.

Every GitSkiff image is on Debian trixie: the Go images on
`debian:trixie-slim`, rails on the official `ruby:4.0.10-slim-trixie`, which is
built from the same `debian:trixie-slim` (one glibc / openssl, one security
update cadence, and the base layer is shared when both are pulled at the same
time). The ruby image is pinned to the patch release because the Gemfile
requires `ruby '4.0.10'` exactly; bump the two together. It is already as lean
as a self-compiled Ruby would be, and it is rebuilt upstream for Ruby and
Debian security fixes.

`Dockerfile.go-base` adds make and Go from the official tarball (pinned by its `GO_VERSION` build arg, the one
place to bump Go) on top of it, and no sources, so it only rebuilds on a
version change. The `golang` image is not used: it ships git, svn, mercurial
and a C toolchain that only gitaly needs. `docker buildx bake` builds go-base
on demand and hands it to the Go targets as a named context; for a standalone
`docker buildx build` of a Go image, build it first and pass it in by tag:

```bash
docker buildx build -f docker/Dockerfile.go-base -t gitskiff/go-base:$GITSKIFF_REVISION --load .
docker buildx build -f docker/Dockerfile.gitaly \
  --build-context gitskiff/go-base=docker-image://gitskiff/go-base:$GITSKIFF_REVISION \
  -t gitskiff/gitaly:$GITSKIFF_REVISION --build-arg GITSKIFF_REVISION --load .
```

git comes from Debian, installed with apt in the gitaly image only: gitaly
needs git 2.47.0 or newer (`golang/gitaly/internal/git/version.go`), which
trixie has (2.47.x, bookworm only 2.39). Debian security updates reach git
with a rebuild. The gitaly build stage adds build-essential, cmake and git
(to fetch the libgit2 source for git-hook) on top of go-base. Only gitaly
and the helpers it spawns are built. The rails image has no
git at all: Rails never runs the git CLI, it talks to gitaly over gRPC.

## Runtime configuration

No secrets are baked into the images. Secrets left empty in the environment
are read from `/run/gitskiff/secrets/` (see [Secrets](#secrets)). Each
entrypoint renders its config
from the templates in `docker/<image>/` (copied into the image) with
`envsubst`, using only the variables below. A config file mounted at the
target path is used as is and skips rendering.

| Image | Rendered config | Env | Volumes |
|---|---|---|---|
| `gitaly` | `gitaly.toml`, `git-hook/config/{pre-receive,update}.yml` | `GITALY_STORAGE_NAME` (= container hostname), `GITSKIFF_RAILS_URL`, `GITSKIFF_INTERNAL_TOKEN` (also the gRPC auth secret) | `/home/git/repositories` |
| `git-gate` | `gate/config/{http-gate,ssh-gate}.yml` | `GITSKIFF_RAILS_URL`, `GITSKIFF_INTERNAL_TOKEN`, `GITSKIFF_HOST`, `GITSKIFF_PROTOCOL`, `SSH_GATE_STATUS_TOKEN` (random if unset), `GITSKIFF_REPO_PREFIX` (optional: the absolute prefix the gates strip from repository paths, default `/home/git/repositories/` — the gitaly storage path; set it only when the repositories live elsewhere, as `bin/dev` does) | `/opt/gitskiff/gate/keys` (SSH host key, generated on first start) |
| `lfsd` | `lfsd/config/lfsd.ini` (`LFSD_CONFIG_PATH`) | `GITSKIFF_HOST`, `GITSKIFF_PROTOCOL`, `GITSKIFF_INTERNAL_TOKEN`, `DB_HOST`, `DB_PORT`, `LFS_DB_NAME`, `DB_USERNAME`, `DB_PASSWORD`, `DB_SSLMODE`, `REDIS_HOST`, `REDIS_PORT`, `REDIS_PASSWORD`, `S3_ACCESS_KEY`, `S3_SECRET_KEY`, `S3_PUBLIC_ENDPOINT` (S3 as seen from git-lfs clients) | |
| `mcp` | `mcp/config/mcp.yml` | `GITSKIFF_HOST`, `GITSKIFF_PROTOCOL`, `GITSKIFF_RAILS_URL`, `GITSKIFF_INTERNAL_TOKEN`, `REDIS_HOST`, `REDIS_PORT`, `REDIS_PASSWORD` | |

git-gate runs both gates; the container exits when either one does.

## Operations cheatsheet

Commands below run from `docker/`. If using optional infrastructure, keep
the same `--infra` and `--profile` arguments for all lifecycle operations.

```bash
./compose.sh prod up -d
docker ps -a

# stop and remove all containers in this compose repo (keep volumes)
./compose.sh prod down --remove-orphans

# restart rails
./compose.sh prod restart rails
# tail container logs
./compose.sh prod logs -f rails
./compose.sh prod logs --tail=200 gateway

# clean all build cache
docker builder prune --all --force
```

## Configuration validation

From the repository root, the standalone configuration suite runs real
Compose merges with fixture settings and no Docker daemon, application boot,
or database migration:

```bash
ruby -Itest test/config/compose_test.rb
```

It verifies the complete dev service set, customer-domain propagation,
production's absence of bundled infrastructure and internal host ports,
optional database profiles, persistent mounts, and required credentials.
Use `docker/compose.sh prod config --quiet` to validate an operator's own
settings without starting services or printing credentials.

## Frontend assets (public/assets)

Assets are compiled during the image build (`rails assets:precompile` in a
build stage, with the Gemfile `:assets` group loaded) and shipped in the image
at `public/assets`. The Tailwind compiler (`tailwindcss-rails`) and the CSS
sources stay in the build stage; the runtime image cannot recompile assets.

Every frontend dependency ships with the source, so a deployment never
loads anything from the internet — required for private networks where
browsers cannot reach a CDN. Remix Icon (font + CSS) and the Flatpickr CSS
live in `vendor/assets/`; the JavaScript packages (Turbo, Stimulus,
flatpickr, sortablejs, Chart.js, CodeMirror and its legacy language modes,
Mermaid, Swagger UI) in `vendor/javascript/`, pinned by
`config/importmap.rb`. The image build fails if an import map pin or a
layout points at a remote URL. Versions and the upgrade procedure:
`vendor/javascript/README.md`. The full compile and request path is in
[docker/frontend-assets.md](../../docker/frontend-assets.md).

compose mounts no application source into the rails container. The build
also produces `gitskiff/gateway`: nginx with exactly this build's compiled
assets (each also stored as `.gz` for `gzip_static`), built in the same bake
run as the rails image so both agree on the fingerprinted names. The nginx
config stays mounted from `docker/nginx/`. Ship and run the two images of
one version together:

```bash
# After rebuilding the images (CSS/JS changed)
./compose.sh prod up -d rails gateway

# Inspect the assets the gateway serves
./compose.sh prod exec gateway ls /var/www/gitskiff/public/assets
```

A request for an asset the gateway does not have (a page still open from the
previous version asking for an old fingerprint) falls through to Rails;
Turbo reloads a page whose stylesheet or script fingerprints changed.

## `The asset 'tailwind.css' was not found in the load path`

The image build fails if the manifest has no `tailwind.css`, so a running
image always ships it. The error means the container runs an image built
before that check, or the page is served by a container started from another
image: rebuild and recreate it (`./compose.sh prod up -d rails gateway`).
