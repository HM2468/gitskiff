# lfsd — gitskiff Git LFS server

Standalone Git LFS server for gitskiff. Implements the LFS batch API and the
basic transfer adapter (upload, download, verify) with two storage backends:
local filesystem and S3-compatible object storage (AWS S3, MinIO) via
presigned redirects. lfsd never authorizes git clients itself: http-gate
(HTTPS) and ssh-gate (SSH) check the user against the Rails internal API and
forward HMAC-signed requests, and lfsd only verifies that signature. gitaly
is not involved: LFS objects never enter the
git repositories, which only hold pointer files.

## Upstream and license

**lfsd is a fork of an open-source project by Joe Chen.** The original project is
[git-lfs-server](https://github.com/unknwon/git-lfs-server) (module
`unknwon.dev/git-lfs-server`), copyright (c) 2026 Joe Chen and licensed under
the MIT License; the original copyright notice is kept in [LICENSE](LICENSE).
GitSkiff does not claim ownership of the upstream code.

This directory was imported into GitSkiff on 2026-09-05 and then customized
for GitSkiff. These changes are maintained by GitSkiff only — they are not part
of the upstream project, and its author does not support them. Report problems
with this fork to GitSkiff, not upstream.

| | Version |
|---|---|
| Upstream base | commit [`a05d57b`](https://github.com/unknwon/git-lfs-server/commit/a05d57b7dea4918045f3612beefb8e40222b32ce) (2026-05-17; upstream publishes no release tags) |
| This fork | module `gitskiff.dev/lfsd`, binary `lfsd` |

GitSkiff customizations on top of the upstream base:

- GitHub / GitLab forge backends removed: clients reach lfsd only through
  the GitSkiff gates, which authorize them against Rails; every lfsd
  endpoint requires the internal HMAC signature
- Pure-SSH transfer (`git-lfs-transfer`, git-lfs 3.0+) served over an
  HMAC-signed HTTP Upgrade from ssh-gate (`internal/transfer`)
- HMAC-signed admin API for listing LFS objects (Rails LFS files page),
  unlinking a deleted repository and backfilling legacy links
- Repositories are keyed by the gitskiff `repos.id`, never by the
  owner/repo path a client uses — a rename or transfer changes nothing
- Database, janitor and storage backends (filesystem / S3 presign) adjusted
  for GitSkiff
- Config reworked (`config/lfsd.dev.ini.tmpl`, new defaults in
  `internal/embed/config.ini`); Makefile build added; Go 1.26
- Upstream CI workflows, moon config and integration tests removed

## Client requirements

**git-lfs 3.0 or newer.** SSH remotes use only the pure-SSH protocol
(`git-lfs-transfer`); the legacy `git-lfs-authenticate` flow is not
implemented, so older clients cannot use LFS over SSH.

## Architecture

```
git client (git-lfs)
  HTTP  http://gitskiff.test/<owner>/<repo>.git/info/lfs  (Basic: username + PAT/password)
        -> nginx location /info/lfs/ -> http-gate
        -> http-gate: credentials authorized like push / clone (POST /api/v1/internal/authorize/access;
           batch: by its operation, PUT object / verify: push, GET object: clone);
           the answer carries the repository id (rid)
        -> /internal/repos/<rid><original path>, HMAC-signed, -> lfsd :3356
  SSH   ssh git@host git-lfs-transfer <owner>/<repo> upload|download
        -> ssh-gate: key authorized like push / clone (POST /api/v1/internal/authorize/access)
        -> HMAC-signed GET /internal/transfer/<rid>?operation=, Upgrade: git-lfs-transfer
        -> lfsd speaks git-lfs-transfer over the upgraded stream
        v
lfsd    auth: the internal HMAC signature only (X-Internal-* headers, Redis nonce
              store); batch / verify signatures cover the body, object
              PUT / GET ones don't (streamed; the oid and size pin the content)
        repo: the gitskiff repos.id in the signed path ({rid}); the owner/repo
              path after it is the client's own and only builds the hrefs
        meta: PostgreSQL (objects, repo_objects keyed by repo_id; global SHA-256 dedup)
        data: filesystem or S3 presign
        janitor: sweeps orphaned and unreferenced objects every 30min
```

## Endpoints

| Method | Path | Purpose |
|--------|------|---------|
| POST | `/internal/repos/{rid}/{owner}/{repo}/info/lfs/objects/batch` | Batch API (upload/download planning), via http-gate |
| GET | `/internal/repos/{rid}/{owner}/{repo}/info/lfs/objects/{oid}` | Download (proxied or 307 presigned), via http-gate |
| PUT | `/internal/repos/{rid}/{owner}/{repo}/info/lfs/objects/{oid}` | Upload (proxied or 307 presigned), via http-gate |
| POST | `/internal/repos/{rid}/{owner}/{repo}/info/lfs/objects/verify` | Verify a presigned upload landed, via http-gate |
| GET | `/internal/transfer/{rid}?operation=upload\|download` | git-lfs-transfer session for ssh-gate (HTTP Upgrade) |
| GET | `/admin/repos/{rid}/objects[/{oid}]` | Object list / download for the Rails LFS files page; the download takes `?filename=` and answers an attachment saved under that name (streamed, or 307 to a presigned URL carrying the disposition) |
| POST | `/admin/repos/{rid}/objects/missing` | Body `{"oids": [...]}` (at most 1000) → `{"missing": [...]}`: those without a verified object linked to the repository. Rails asks before accepting a push that adds LFS pointers |
| DELETE | `/admin/repos/{rid}/links` | Remove every link of a repository Rails deletes → `{"unlinked": N}`; the janitor then deletes the objects no other repository has |
| GET | `/admin/repo-links` | State of the legacy-link backfill → `{"legacy_column", "legacy_links", "unresolved": [{"repo_name", "links"}], "repos": [{"repo_id", "links"}]}` |
| POST | `/admin/repo-links/backfill` | Body `{"map": {"owner/repo": rid}}`: move the legacy links of each name onto its id in one transaction → `{"moved", "duplicates", "recounted", "unresolved"}`; 400 on an empty name or an id ≤ 0, `{"skipped": true, "reason": "no legacy column"}` once finalized |
| POST | `/admin/repo-links/finalize` | Once no link lacks an id: make `repo_id` NOT NULL and drop the legacy column → `{"dropped": true}`; 409 with `{"remaining": N}` while links remain |
| GET | `/healthz` | Health check (DB ping), the only unsigned endpoint |

`{rid}` is the gitskiff `repos.id` the caller put there after authorizing
the request (http-gate and ssh-gate from the Rails authorize answer, Rails
itself on the admin endpoints); a value that is not a positive integer is
answered 400. Every endpoint but `/healthz` rejects requests without a
valid internal signature (401), so lfsd must not be exposed to clients
directly.

## Repository identity and the legacy backfill

Links between objects and repositories (`repo_objects.repo_id`) are keyed
by the gitskiff `repos.id`, so a team or repository rename, a namespace
change or a transfer needs no synchronization here. Databases created
before that (`repo_objects.repo_name`, an owner/repo path) are prepared at
startup: `repo_id` is added nullable and `repo_name` is made nullable, so
new links can be written while the old ones wait. The Rails task
`bin/rails lfsd:backfill` then reads `/admin/repo-links`, moves the legacy
links of each name onto its repository id (`/admin/repo-links/backfill`,
in place and in one transaction so no object passes through
`repo_count = 0` between statements — the janitor deletes such objects on
sight) and finally drops the legacy column (`/admin/repo-links/finalize`).
Until then every startup logs a reminder.

Locks API is not implemented (over SSH, `list-lock` answers an empty list
and `lock` / `unlock` answer 501).

## Build and run

Requires Go 1.26.11 (the `go` directive of `go.mod`, the minimum of every
project under `golang/`). Requires PostgreSQL — it is the only supported
database (single gorm postgres driver, no fallback).

```bash
make build    # -> _build/bin/lfsd
make test
make lint
```

## Running in GitSkiff

- **`bin/dev`** runs lfsd from the `gitskiff/lfsd:dev` image (`docker/Dockerfile.golang`, built by `bin/dev-go build lfsd`) as the container `gitskiff-dev-lfsd`, host port 3356, network alias `lfsd` — the address http-gate and ssh-gate sign LFS requests on to. `docker/lfsd/entrypoint.sh` renders `lfsd.ini` from `docker/lfsd/lfsd.ini.tmpl` on every start, so a Go change needs `bin/dev-go build lfsd` and a restart of `bin/dev`. See [docs/operations/development.md](../../docs/operations/development.md#5-go-services).
- **`bin/test`** builds the binary natively (`golang/build-all.sh lfsd`) and starts it from `Procfile.test` with the config `bin/render-integration-lfsd` renders from `config/lfsd.dev.ini.tmpl` — the batch hrefs point at the integration nginx and http-gate, as in production. See [docs/testing/testing.md](../../docs/testing/testing.md).
- **A deployment** runs the same image as the `lfsd` service of `docker/compose.yml`: the entrypoint renders the template with the site's environment (`GITSKIFF_HOST`, `DB_*`, `LFS_DB_NAME`, `S3_*`, `GITSKIFF_INTERNAL_TOKEN`, … from `docker/.env` / `docker/config.yml`). See [docs/operations/deployment.md](../../docs/operations/deployment.md).

The templates, one per place lfsd runs: `config/lfsd.dev.ini.tmpl` (a natively built lfsd — `envsubst` it into `config/lfsd.ini`, which is git-ignored, for a run by hand; `bin/render-integration-lfsd` renders the test stack's copy) and `docker/lfsd/lfsd.ini.tmpl` (the image).

## Configuration

Run with `LFSD_CONFIG_PATH` pointing at an INI override (defaults embedded in
`internal/embed/config.ini`; `${VAR}` values expand from the environment):

```ini
[server]
LISTEN_ADDRESS = 127.0.0.1:3356
EXTERNAL_URL   = http://gitskiff.test
[database]
NAME = gitskiff_lfs
[auth]
INTERNAL_TOKEN = <Settings.gitskiff.internal_token>
[storage]
TYPE   = filesystem          ; or s3-presign
SCHEME = file://
ROOT   = /var/lib/gitskiff/lfs-objects
TEMP_DIR = %(ROOT)s/.tmp
[log]
LEVEL = debug
```

`s3-presign` additionally takes `BUCKET`, `ACCESS_KEY_ID`, `SECRET_ACCESS_KEY`,
`ENDPOINT`, `REGION` (`auto` for MinIO, real region for AWS S3), and
`PATH_STYLE` (true for MinIO, false for AWS virtual-hosted buckets). Uploads
are checksum-pinned via `x-amz-checksum-sha256`, so corrupted uploads are
rejected by the storage itself.

## Rails contract

lfsd calls nothing on Rails. Rails calls lfsd's signed `/admin` endpoints
(`Lfsd::Client`: the LFS files page through `Repos::LfsObjectsService`, the
backfill through `bin/rails lfsd:backfill`, repository deletion through
`Lfsd::UnlinkRepoJob`), naming repositories by `repos.id`; client
authorization happens in the gates through
`POST /api/v1/internal/authorize/access`, whose answer carries the
repository id the gates put into the signed path.

The database tests under `internal/database/` drop and recreate the tables
of the database named by `LFSD_TEST_DSN` (a keyword/value DSN whose
`dbname` must contain `test`) and are skipped without it:

```bash
LFSD_TEST_DSN='host=127.0.0.1 port=5432 user=postgres password=... dbname=lfsd_test sslmode=disable' make test
```
