# GitGate

GitGate is a **Git access gateway**: the layer between git clients and the Git storage backend (Gitaly) that handles protocol access, authorization and traffic forwarding.

```mermaid
flowchart LR
    C[git client] -- "HTTP smart protocol" --> H[http-gate]
    C -- "SSH" --> S[ssh-gate]
    H -- authorize / route --> A[(Auth Server)]
    S -- authorize / route --> A
    H -- "gRPC (git data stream)" --> G[(Gitaly<br/>git storage service)]
    S -- "gRPC (git data stream)" --> G
    H -. optional cache .-> R[(Redis)]
```

Modeled on gitlab-shell and aimed at **self-hosted deployments**: the module is named `gitgate`, a purely local module with no dependency on any remote repository.

## Features

- **http-gate**: HTTP Git smart protocol proxy
  - clone / fetch (`git-upload-pack`), push (`git-receive-pack`)
  - ref advertisement (`/info/refs`), archive download (`/repository/archive/...`, Basic auth)
  - raw file download (`/raw/...`) with ETag/304, redirect of public repos to a dedicated domain, and signed redirects for LFS pointers
  - Git LFS Batch API (`/info/lfs/objects/batch`, `verify`, `objects/{oid}`): authorizes like push / clone (batch by its `operation`), then proxies to lfsd with an HMAC signature; object bodies stream unbuffered
- **ssh-gate**: SSH Git proxy
  - `git-upload-pack` / `git-receive-pack` / `git-upload-archive`
  - `git-lfs-transfer` (Git LFS over SSH, git-lfs 3.0+): authorizes the key like push / clone, then pipes the session to lfsd over an HMAC-signed HTTP Upgrade
  - SSH public key authentication (backed by the auth server's authorized_keys lookup)
- **Authorization and routing**: every request is first authorized by the auth server, which returns the storage node and repo path; the request is then forwarded to that Gitaly. Authorization results can optionally be cached in Redis
- **Security**: error messages returned to clients are sanitized (absolute repo paths and backend IPs are masked); hidden refs control the visibility of internal refs; non-fast-forward pushes can be disabled per repo

## Build

Requires Go 1.26+.

```bash
# Build everything (output in _build/bin/)
make

# Build individually
make build-http     # → _build/bin/http-gate
make build-ssh      # → _build/bin/ssh-gate

# Run tests
make test

# Install to /opt/gitgate (override with PREFIX=)
make install PREFIX=/usr/local
```

`CGO_ENABLED=0` is on by default, producing fully static binaries on Linux.

## Configuration

Both services use YAML config; templates are in [`config/`](config/):

- `http-gate.yml.example`
- `ssh-gate.yml.example`

By default the config is read from `config/` in the binary's directory; use `-c` to give a path. `$APPDIR` in the config expands to the binary's directory.

Key settings:

| Setting | Description |
|------|------|
| `app.address` | Listen address (required; the templates use `0.0.0.0:8806` for http-gate and `0.0.0.0:22` for ssh-gate) |
| `app.auth_server` | Auth server URL (required) |
| `app.internal_token` | Secret for calling the auth server's internal API |
| `grpc.port` | Gitaly gRPC port; gRPC auth signs with `app.internal_token` (= gitaly `[auth] token`) |
| `auth_cache.mode` | Redis authorization cache: `""` (off) / `normal` / `sentinel` / `cluster` |
| `host_keys` | ssh-gate host key list |

## Running

```bash
./http-gate -c /path/to/http-gate.yml
./ssh-gate  -c /path/to/ssh-gate.yml

# Common flags
#   -d | --daemon   run in the background
#   -s stop         stop (SIGTERM via the pid file)
#   -s restart      graceful restart (SIGUSR1)
#   --stdlog        log to stdout (ignored in daemon mode)
```

## Upstream dependencies

| Dependency | Purpose |
|------|------|
| [Gitaly](https://gitlab.com/gitlab-org/gitaly) | Git storage backend (gRPC); the component that actually reads and writes git data |
| Auth Server | Your own auth service: authorizes git operations, resolves public keys, issues LFS tokens (internal API contract in [CLAUDE.md](CLAUDE.md)) |

The Gitaly client code (protobuf stubs, client pool / dial, streamio) is imported from the local gitaly module (`gitskiff.dev/gitaly/v15`, `replace => ../gitaly` in `go.mod`); `internal/gitalyssh/` holds the SSH session proxying on top of it.

## Layout

```
gitgate/
├── server/
│   ├── http-gate/        # HTTP Git proxy (routes.go routing / gitaly.go forwarding / raw.go / archive.go)
│   └── ssh-gate/         # SSH Git proxy (session.go session dispatch / gitaly.go forwarding)
├── internal/
│   ├── gate/             # Basic utilities (string concatenation, path handling, session IDs)
│   ├── proxy/            # Code shared by both servers (stream copy, hidden-refs config, gRPC address, shared config types)
│   ├── auth/             # Auth server client (HTTP/SSH decoding, authorization, Redis cache, error sanitization)
│   ├── logging/          # Access / error logs
│   ├── cli/              # Command-line flag parsing
│   ├── appctl/           # Process lifecycle (PID file, graceful shutdown, daemonization)
│   └── gitalyssh/        # SSH session proxying to Gitaly
└── config/               # Config templates
```
