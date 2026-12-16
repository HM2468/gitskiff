# Codebase Overview

## Module

```
gitgate
```

Local-only module name (no remote repository); all imports resolve to files in this repo, e.g. `gitgate/internal/...`.

Go 1.26.

## Build

```bash
# Build all binaries (Linux and macOS)
make

# Build individually
make build-http        # → ./_build/bin/http-gate
make build-ssh         # → ./_build/bin/ssh-gate

# Run tests
make test

# Install to /opt/gitgate (override with PREFIX=...)
make install PREFIX=/usr/local
```

`CGO_ENABLED=0` by default — produces fully static binaries on Linux.

---

## Architecture

Two independent proxy servers sharing packages under `internal/`.

```
gitgate/
├── server/
│   ├── http-gate/     # HTTP Git smart protocol proxy
│   └── ssh-gate/      # SSH Git proxy
└── internal/
    ├── gate/           # Shared utilities (StrCat, AppDir, PathNodeCanonicalize)
    ├── proxy/          # Code shared by both servers (CopyTo, hidden-refs git opts,
    │                   #   GrpcAddress/HostPort, shared Log/GRPC config types)
    ├── auth/           # Auth server API client (decode HTTP/SSH, authorize, Redis cache,
    │                   #   SSH key lookup, error sanitization)
    ├── logging/        # Structured access/error logging
    ├── cli/            # CLI flag parsing + terminal color helpers
    ├── appctl/         # Graceful server lifecycle + PID management
    └── gitalyssh/      # SSH session proxying to Gitaly (UploadPack/ReceivePack/UploadArchive
                        #   + stdin/stdout stream handler). Everything else (gitalypb, client
                        #   pool/dial, streamio) is imported from the local gitaly module:
                        ##  gitskiff.dev/gitaly/v15 (go.mod: replace => ../gitaly)
```

---

## http-gate

**Listen**: configurable `app.address` (default `:80` or `:8080`)

### Routes

| Method | Path pattern | Handler | Description |
|--------|-------------|---------|-------------|
| GET | `/{owner}/{repo}/info/refs?service=git-upload-pack\|git-receive-pack` | `handleInfoRefs` | Smart HTTP ref advertisement |
| POST | `/{owner}/{repo}/git-upload-pack` | `handleUploadPack` | Git clone/fetch (download) |
| POST | `/{owner}/{repo}/git-receive-pack` | `handleReceivePack` | Git push |
| GET | `/{owner}/{repo}/repository/archive/{revision_with_format}` | `handleArchiveDownload` | Download archive (Basic auth) |
| GET/HEAD | `/{owner}/{repo}/raw/{ref_with_path}` | `handleRaw` | Raw file content |
| POST | `/{owner}/{repo}/info/lfs/objects/batch` | `handleLFSBatch` | Git LFS Batch API: authorizes by the body's `operation` (upload = push, download = clone), proxies to `lfs.server/internal/repos/<rid>/<original path>` with a body-covering internal signature |
| POST | `/{owner}/{repo}/info/lfs/objects/verify` | `handleLFSVerify` | LFS upload verify (push), signed with its body |
| GET/PUT | `/{owner}/{repo}/info/lfs/objects/{oid}` | `handleLFSObject` | LFS object download (clone) / upload (push), streamed; signed without the body, lfsd redirects passed back to the client |

Every LFS forward names the repository by the `rid` of the authorize answer (`/internal/repos/<rid>/…`): lfsd keys its object links by that id, so a rename or transfer changes nothing on its side. The client's owner/repo path after it only builds the hrefs; an answer without a positive `rid` is answered 502 and never forwarded.
| GET | `/http-gate/status` | `handleStatus` | Health check |

### Middleware

- `Middleware`: injects response headers (X-Request-Id, X-Frame-Options, Server)

---

## ssh-gate

**Listen**: configurable `app.address` (default `:22`)

### SSH Commands dispatched

| Command | Handler | Description |
|---------|---------|-------------|
| `git-upload-pack <pwn>` | `uploadPack` | Clone/fetch |
| `git-receive-pack <pwn>` | `receivePack` | Push |
| `git-upload-archive <pwn>` | `uploadArchive` | Archive download |
| `git-lfs-transfer <pwn> upload\|download` | `lfsTransfer` | Git LFS over SSH (git-lfs 3.0+): authorizes like push/clone, then pipes the session to lfsd over a signed HTTP Upgrade (`GET <lfs.server>/internal/transfer/<rid>?operation=`, the `rid` of the authorize answer; without one the session is refused) |
| `status <token>` | `handleStatus` | Health check |
| _(no command)_ | `prompt` | SSH welcome message |

---

## Downstream API (Auth Server)

Both gates call a configurable `auth_server` over HTTP with an `internal_token`.

### Endpoints called

| Method | Path | Purpose |
|--------|------|---------|
| POST | `/api/v1/internal/authorize/access` | Authorise a git operation (clone/push). Returns storage address, repo path, project metadata. |
| POST | `/api/v1/internal/authorize/raw` | Authorise a raw file request. Returns ref, file path, public/visibility flags. |
| GET | `/api/v1/internal/authorized_keys?fingerprint=<fp>` | Look up SSH public key by fingerprint. |
| GET | `/api/v1/internal/discover?kid=<id>` | Resolve key ID to username (used after SSH key auth). |

### Auth request body (`POST /authorize/access`)

```json
{
  "cmd": 0,          // 0=upload-pack, 1=receive-pack, 2=upload-archive, 3=archive, 6=raw
  "is_info": true,   // true for info/refs endpoints
  "internal_token": "...",
  "username": "...", "password": "...",
  "pwn": "owner/repo",
  "action": "download_code|push_code|download_project_raw",
  "src": "client-ip",
  "kid": 12345,       // SSH key ID (0 for HTTP)
  "client_host": "git.example.com",
  "referer": "...", "ref_with_path": "...", "access_token": "..."
}
```

### Auth response

```json
{
  "result": 0,        // 0=OK; see auth.go for error codes
  "uid": 123,
  "address": "storage-node-hostname",
  "path": "/absolute/path/to/repo.git",
  "rid": 456,         // repository id; names the repository to lfsd (LFS forwards only)
  "is_public": true,
  "href": "...",      // redirect URL (result=31)
  "ref": "main",      // for raw
  "file_path": "README.md",
  "dnffs": false,     // deny non-fast-forwards
  "is_private": false,
  "hidden_refs": ["refs/internal/..."]
}
```

---

## Downstream: Gitaly gRPC

The gates proxy all git data to a **Gitaly** gRPC server (GitLab's git storage daemon).

### Services used

| gRPC Service | Methods |
|-------------|---------|
| `SmartHTTPService` | `InfoRefsUploadPack`, `InfoRefsReceivePack`, `PostUploadPackWithSidechannel`, `PostReceivePack` |
| `SSHService` | `SSHUploadPackWithSidechannel`, `SSHReceivePack`, `SSHUploadArchive` |
| `CommitService` | `TreeEntry` (raw file), `FindCommit` (archive) |
| `RepositoryService` | `GetArchive` |

Connection is pooled (`gitskiff.dev/gitaly/v15/client/pool.go`, via local `../gitaly` replace). Transport is `tcp://host:port`, optionally with a bearer token. The pool's dialer wraps every connection with the sidechannel handshaker (`client.DialSidechannel` + one `SidechannelRegistry` per server), so both upload-pack RPCs exchange their pack data over a raw yamux stream multiplexed on the gRPC connection instead of gRPC messages; access-log byte counts come from `proxy.CountingReader`/`CountingWriter` around the client-facing streams.

---

## Key Internal Packages

### `internal/gate`

Small shared utilities:

- `StrCat(...string) string` — fast string concatenation
- `ByteCat(...string) []byte`
- `MB = 1024*1024`
- `AppDir() string` — directory of the running binary
- `PathNodeCanonicalize(path) string` — sanitizes `owner/repo` path
- `StrSplitSkipEmpty(s, sep, n)` — split skipping empties
- `NewSessionID() string` — random request session id

### `internal/appctl`

Graceful server lifecycle:

- `NewExServer(name, pidFile, srv) *ExServer`
- `(*ExServer).ListenAndServeEx() error` — writes PID, serves, shuts down on SIGTERM/SIGINT/SIGUSR1
- `AppDaemonizedEx(name, pidFile, errLog) error` — daemonize
- `AppExit(name, pidFile, force) error` — stop via PID file
- `NewAppRestart(name, pidFile) error` — send SIGUSR1

---

## Configuration Files

Both servers use YAML config. Templates in `config/`:

- `http-gate.yml.example`
- `ssh-gate.yml.example`

http-gate's `lfs.server` is lfsd's internal base URL (empty = LFS disabled,
LFS routes answer 404); `lfs.token` signs the raw-file redirect for LFS
pointers. lfsd itself is never routed by nginx. Both gates forward LFS
requests under the repository id of the authorize answer
(`/internal/repos/<rid>/…`, `/internal/transfer/<rid>`), never under the
client's path alone: lfsd keys object links by `repos.id`, which a team or
repository rename does not change.

`$APPDIR` in path values expands to the binary's directory.
