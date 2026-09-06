# lfsd — gitskiff Git LFS server

Standalone Git LFS server for gitskiff. Implements the LFS batch API and the
basic transfer adapter (upload, download, verify) with two storage backends:
local filesystem and S3-compatible object storage (AWS S3, MinIO) via
presigned redirects. Authorization is delegated to the gitskiff Rails app
through its internal API. gitaly is not involved: LFS objects never enter the
git repositories, which only hold pointer files.

## Architecture

```
git client (git-lfs)
  HTTP  http://gitskiff.local/<owner>/<repo>.git/info/lfs  (Basic: username + PAT/password)
  SSH   git-lfs-authenticate -> ssh-gate -> Rails issues a 1h sharedtoken -> HTTP
        v
nginx  location /info/lfs/ -> lfsd :3356
        v
lfsd    auth: POST /api/internal/lfs/authorize on Rails (cached ~5min)
        meta: PostgreSQL (objects, repo_objects; global SHA-256 dedup)
        data: filesystem or S3 presign
        janitor: sweeps orphaned and unreferenced objects every 30min
```

## Endpoints

| Method | Path | Purpose |
|--------|------|---------|
| POST | `/{owner}/{repo}/info/lfs/objects/batch` | Batch API (upload/download planning) |
| GET | `/{owner}/{repo}/info/lfs/objects/{oid}` | Download (proxied or 307 presigned) |
| PUT | `/{owner}/{repo}/info/lfs/objects/{oid}` | Upload (proxied or 307 presigned) |
| POST | `/{owner}/{repo}/info/lfs/objects/verify` | Verify a presigned upload landed |
| GET | `/healthz` | Health check (DB ping) |

Locks API is not implemented.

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
EXTERNAL_URL   = http://gitskiff.local
[database]
NAME = gitskiff_lfs
[auth]
AUTH_SERVER    = http://127.0.0.1:3000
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

- `POST /api/internal/authorize/lfs` — ssh-gate's `git-lfs-authenticate`
  handler; issues the sharedtoken (`Repos::LfsTokenService`).
- `POST /api/internal/lfs/authorize` — lfsd's per-request authorization check.
  Accepts either a sharedtoken (SSH flow) or plain username/PAT credentials
  (verified via `GitApi::AccessService`, the same chain as git smart HTTP).
  Returns `{result, read, write, expires_at}`; `expires_at` drives the lfsd
  auth cache TTL.
