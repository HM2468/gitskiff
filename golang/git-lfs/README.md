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
- HMAC-signed admin API for listing LFS objects (Rails admin pages)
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
           batch: by its operation, PUT object / verify: push, GET object: clone)
        -> same request, HMAC-signed, -> lfsd :3356
  SSH   ssh git@host git-lfs-transfer <owner>/<repo> upload|download
        -> ssh-gate: key authorized like push / clone (POST /api/v1/internal/authorize/access)
        -> HMAC-signed GET /internal/transfer/<owner>/<repo>?operation=, Upgrade: git-lfs-transfer
        -> lfsd speaks git-lfs-transfer over the upgraded stream
        v
lfsd    auth: the internal HMAC signature only (X-Internal-* headers, Redis nonce
              store); batch / verify signatures cover the body, object
              PUT / GET ones don't (streamed; the oid and size pin the content)
        meta: PostgreSQL (objects, repo_objects; global SHA-256 dedup)
        data: filesystem or S3 presign
        janitor: sweeps orphaned and unreferenced objects every 30min
```

## Endpoints

| Method | Path | Purpose |
|--------|------|---------|
| POST | `/{owner}/{repo}/info/lfs/objects/batch` | Batch API (upload/download planning), via http-gate |
| GET | `/{owner}/{repo}/info/lfs/objects/{oid}` | Download (proxied or 307 presigned), via http-gate |
| PUT | `/{owner}/{repo}/info/lfs/objects/{oid}` | Upload (proxied or 307 presigned), via http-gate |
| POST | `/{owner}/{repo}/info/lfs/objects/verify` | Verify a presigned upload landed, via http-gate |
| GET | `/internal/transfer/{owner}/{repo}?operation=upload\|download` | git-lfs-transfer session for ssh-gate (HTTP Upgrade) |
| GET | `/admin/repos/{owner}/{repo}/objects[/{oid}]` | Object list / download for the Rails LFS files page; the download takes `?filename=` and answers an attachment saved under that name (streamed, or 307 to a presigned URL carrying the disposition) |
| GET | `/healthz` | Health check (DB ping), the only unsigned endpoint |

Every endpoint but `/healthz` rejects requests without a valid internal
signature (401), so lfsd must not be exposed to clients directly.

Locks API is not implemented (over SSH, `list-lock` answers an empty list
and `lock` / `unlock` answer 501).

## Build and run

Requires Go 1.26+ (same minimum as every project under `golang/`).
Requires PostgreSQL — it is the only supported database (single gorm
postgres driver, no fallback).

```bash
make build    # -> _build/bin/lfsd
make test
```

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
(`Repos::LfsObjectsService`) for the repository LFS settings page; client
authorization happens in the gates through `POST /api/v1/internal/authorize/access`.
