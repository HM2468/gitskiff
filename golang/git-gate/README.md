# GitGate

GitGate is a **Git access gateway**: the layer between git clients and the Git storage backend (Gitaly) that handles protocol access, authorization and traffic forwarding.

```mermaid
flowchart LR
    C[git client] -- "HTTP smart protocol" --> H[http-gate]
    C -- "SSH" --> S[ssh-gate]
    H -- authorize / route --> A[Gitskiff Rails<br/>internal API]
    S -- authorize / route --> A
    H -- "gRPC (git data stream)" --> G[(Gitaly<br/>git storage service)]
    S -- "gRPC (git data stream)" --> G
    H -- "LFS batch / objects (HMAC)" --> L[lfsd]
    S -- "git-lfs-transfer (HMAC)" --> L
    H -. optional cache .-> R[(Redis)]
```

Modeled on gitlab-shell and aimed at **self-hosted deployments**: the module is named `gitgate`, a purely local module with no dependency on any remote repository. In Gitskiff the auth server is the Rails application: every gate request is authorized by `POST /api/v1/internal/authorize/*`, which also names the Gitaly storage and the repository path.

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

Requires Go 1.26.11 (the `go` directive of `go.mod`, the minimum of every `golang/` module).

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

## Running in Gitskiff

- **`bin/dev`** runs both gates from the `gitskiff/git-gate:dev` image (`docker/Dockerfile.golang`, built by `bin/dev-go build git-gate`): one container, `http-gate` on 8806 and `ssh-gate` on 2222, published as host ports 3001 and 3002 for the dev nginx. `docker/git-gate/entrypoint.sh` renders `docker/git-gate/http-gate.yml.tmpl` and `ssh-gate.yml.tmpl` on every start, so a Go change needs `bin/dev-go build git-gate` and a restart of `bin/dev`. See [docs/operations/development.md](../../docs/operations/development.md#5-go-services).
- **`bin/test`** builds the binaries natively (`golang/build-all.sh git-gate`) and starts them from `Procfile.test` with the configs `bin/render-integration-http-gate` / `bin/render-integration-ssh-gate` render from `config/*.dev.yml.tmpl`; they authorize against the in-process Rails of the test run. See [docs/testing/testing.md](../../docs/testing/testing.md).
- **A deployment** runs the same image behind the `gitskiff/gateway` nginx (`docker/compose.yml` service `git-gate`): the entrypoint renders the templates with the site's environment (`GITSKIFF_RAILS_URL`, `GITSKIFF_HOST`, `GITSKIFF_PROTOCOL`, `GITSKIFF_INTERNAL_TOKEN`, … from `docker/.env` / `docker/config.yml`). See [docs/operations/deployment.md](../../docs/operations/deployment.md).

## Configuration

Both services use YAML config; templates are in [`config/`](config/):

- `http-gate.yml.example`, `ssh-gate.yml.example` — the documented reference (what `make install` copies)
- `http-gate.dev.yml.tmpl`, `ssh-gate.dev.yml.tmpl` — a natively built gate in development and in the test stack (`bin/render-dev-configs`, `bin/render-integration-*`)
- `docker/git-gate/*.yml.tmpl` — the image, rendered by its entrypoint

By default the config is read from `config/` in the binary's directory; use `-c` to give a path. `$APPDIR` in the config expands to the binary's directory.

Key settings:

| Setting | Description |
|------|------|
| `app.address` | Listen address (required; the templates use `0.0.0.0:8806` for http-gate and `0.0.0.0:22` for ssh-gate) |
| `app.auth_server` | Auth server URL (required): the Gitskiff Rails application |
| `app.internal_token` | Secret for calling the auth server's internal API |
| `grpc.port` | Gitaly gRPC port; gRPC auth signs with `app.internal_token` (= gitaly `[auth] token`) |
| `auth_cache.mode` | Redis authorization cache: `""` (off) / `normal` / `sentinel` / `cluster` |
| `lfs.server` | http-gate: lfsd's internal base URL for the LFS Batch API and object proxying; empty disables LFS over HTTPS (the LFS routes answer 404) |
| `lfs.token` | http-gate: signs the raw-file redirect for LFS pointers |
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

Health checks: `GET /http-gate/status` (http-gate) and the SSH command `status <token>` (ssh-gate).

## Upstream dependencies

| Dependency | Purpose |
|------|------|
| [Gitaly](../gitaly) | Git storage backend (gRPC); the component that actually reads and writes git data — the Gitskiff fork at `../gitaly` |
| Gitskiff Rails | The auth server: authorizes git operations, resolves public keys, issues LFS tokens. Endpoints and request / response fields are listed in [CLAUDE.md](CLAUDE.md); the contract between the components is in [docs/architecture.md](../../docs/architecture.md#authentication-between-components) |
| [lfsd](../git-lfs) | The Git LFS server the gates forward LFS requests to, HMAC-signed |

The Gitaly client code (protobuf stubs, client pool / dial, streamio) is imported from the local gitaly module (`gitskiff.dev/gitaly/v15`, `replace => ../gitaly` in `go.mod`); `internal/gitalyssh/` holds the SSH session proxying on top of it. The HMAC signing of the LFS forwards uses `gitskiff.dev/internalauth` (`../auth`).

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
