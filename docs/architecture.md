# Architecture

GitSkiff splits the forge along one line: Rails owns the product (users, teams,
repos, permissions and every collaboration workflow), Go services own the Git
and AI-facing protocols, and Gitaly owns repository access and invokes the
custom validation hooks for the remaining read-only path checks.

CI/CD runs through Rails and Sidekiq: events create check runs, Sidekiq sends
signed trigger webhooks to an external executor, and machine API v1 receives
per-run callbacks. Turbo Frames refresh PR results and the merge box;
MergeService enforces required checks on the current head. See
[CI/CD](design/cicd_design.md) and [Jenkins setup](../integrations/jenkins/README.md).

```mermaid
flowchart LR
    subgraph clients["Clients"]
        browser["Browser / API v2 clients"]
        githttp["git over HTTP"]
        gitssh["git over SSH"]
        lfsclient["git-lfs client"]
        ai["AI agents (MCP)"]
    end

    subgraph nginx["nginx"]
        http["HTTP :80 / :443"]
        stream["SSH stream :22"]
    end

    subgraph rails_app["Rails application"]
        puma["Rails / Puma :3000<br/>Web UI, API v2, OAuth 2.1,<br/>/api/v1/internal (HMAC)"]
        sidekiq["Sidekiq jobs"]
    end

    subgraph go["Go services (golang/)"]
        httpgate["http-gate :3001<br/>(git-gate)"]
        sshgate["ssh-gate<br/>(git-gate)"]
        lfsd["lfsd :3356<br/>(git-lfs)"]
        mcp["gitskiff-mcp :3005<br/>(mcp)"]
        gitaly["Gitaly gRPC<br/>(gitaly)"]
        hook["pushguard hooks<br/>(git-hook)"]
    end

    pg[("PostgreSQL")]
    redis[("Redis")]
    repos[("Git repositories<br/>git CLI")]
    objects[("LFS objects<br/>filesystem / S3")]

    browser --> http
    githttp --> http
    lfsclient --> http
    ai --> http
    gitssh --> stream

    http -- "/, /assets, /cable" --> puma
    http -- "info/refs, git-upload-pack,<br/>git-receive-pack, info/lfs/" --> httpgate
    http -- "/mcp" --> mcp
    stream --> sshgate

    httpgate -- "authorize" --> puma
    sshgate -- "authorize, keys" --> puma
    httpgate -- "signed LFS Batch API" --> lfsd
    sshgate -- "signed git-lfs-transfer<br/>upgrade" --> lfsd
    puma -- "signed /admin" --> lfsd
    mcp -- "signed token introspect / exchange,<br/>/api/v2 with exchanged token" --> puma

    httpgate -- "gRPC stream" --> gitaly
    sshgate -- "gRPC stream" --> gitaly
    puma -- "gRPC" --> gitaly
    gitaly --> repos
    repos -- "receive-pack runs" --> hook
    hook -- "push policies" --> puma
    gitaly -- "signed allowed / pre_receive / post_receive" --> puma

    puma --> pg
    puma --> redis
    sidekiq --> redis
    sidekiq --> pg
    sidekiq -- "gRPC" --> gitaly
    lfsd --> pg
    lfsd --> objects
```

nginx is the only public entry point and routes by path: Git smart HTTP and
the Git LFS Batch API go to `http-gate`, `/mcp` to the MCP server and everything else
(web UI, API v2, Action Cable) to Rails. The SSH port is a TCP stream proxied
to `ssh-gate`. `lfsd` has no public route: only the gates and Rails reach it.

## Error pages

- **Error pages**: 4xx are rendered by Rails (`render_403` / `render_404`, or `ErrorsController` as `config.exceptions_app` for escaped exceptions, any method, HTML or JSON). 5xx are never rendered by Rails in production: it answers with the bare status and the gateway serves the static pages in `docker/nginx/errors/` (`nginx/prod/error_pages.conf`; `/api/` is never intercepted). Development shows the Rails debug page. Details: [docker/frontend-assets.md](../docker/frontend-assets.md#6-error-pages)

## Components

| Component                | Source            | Role                                                                                                                                                                                                     |
| ------------------------ | ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Rails application        | app root          | Owns users, teams, repos, permissions and all collaboration workflows; serves the web UI, API v2 and the OAuth 2.1 server; exposes `/api/v1/internal/*` (HMAC-signed) to the Go services                    |
| Sidekiq                  | app root          | Asynchronous jobs: post-receive processing, event bus delivery (mail, webhooks), maintenance                                                                                                             |
| `http-gate` / `ssh-gate` | `golang/git-gate` | Git protocol gateways: authenticate and authorize each request through Rails, then stream `upload-pack` / `receive-pack` to Gitaly over gRPC; they also authorize Git LFS and forward it to lfsd (`http-gate`: the Batch API; `ssh-gate`: `git-lfs-transfer`, git-lfs 3.0+) |
| Gitaly                   | `golang/gitaly`   | Git RPC server; owns repository storage and runs Git operations and the server-side hook lifecycle. |
| pushguard hooks          | `golang/git-hook` | Custom authorization and read-only path checks; compatibility post-receive only drains stdin. Gitaly sends complete push changes to Rails, which owns receipts and ActiveJob delivery. |
| `lfsd`                   | `golang/git-lfs`  | Git LFS batch / transfer API; metadata in PostgreSQL (object links keyed by the gitskiff `repos.id`), objects on the filesystem or S3; trusts only HMAC-signed requests from the gates and Rails, never authorizes clients itself |
| `gitskiff-mcp`           | `golang/mcp`      | MCP server for AI agents; an OAuth resource server; every tool call becomes a Rails `/api/v2` request on the user's behalf                                                                               |

In the Docker deployment, Rails, Sidekiq, Gitaly and the gates run in one
`rails` container (ports above are the defaults; in development SSH listens on
`:2222` and `ssh-gate` on `:3002`). See [deployment.md](operations/deployment.md).

Related design notes: [why Gitaly shells out to the git CLI](git/gitaly_git_cli.md),
[MCP server](api/mcp_server.md),
[API design](api/api_design.md).

For the complete push lifecycle, validation, read-only paths, bulk decisions
and failure recovery, see [Git hook business logic](git/git_hooks.md).

## Authentication between components

Users authenticate once, at the edge, against Rails; every hop behind that is
component-to-component and carries the shared internal secret
(`GITSKIFF_INTERNAL_TOKEN`) instead of user credentials. Rails is the single
authority for who may do what; no Go service keeps its own permission data.

### Who calls whom

| Caller → callee | Credential | What the callee checks |
|-----------------|------------|------------------------|
| Browser → Rails | Devise session cookie (+ CSRF) | the session user; Pundit policies |
| API v2 client → Rails | PAT or OAuth 2.1 access token (`Authorization: Bearer`) | token scopes, then Pundit as the token's user |
| git over HTTPS → http-gate | HTTP Basic: username + password, PAT or OAuth token; none for public pulls | nothing itself: forwards the credentials to Rails `POST /api/v1/internal/authorize/access` |
| git over SSH → ssh-gate | SSH public key | looks the key up in Rails (`GET /api/v1/internal/authorized_keys`), then `POST /api/v1/internal/authorize/access` with the key id |
| git-lfs over HTTPS → http-gate | same Basic credentials as git (git-lfs reuses the remote's) | `authorize/access` like a push or a clone: batch by its `operation`, object `PUT` and `verify` as push, object `GET` as clone |
| git-lfs over SSH → ssh-gate | the SSH key of the session (`git-lfs-transfer`, git-lfs 3.0+) | key lookup + `authorize/access`, `upload` as push, `download` as clone |
| AI agent → MCP | OAuth 2.1 access token bound to the MCP resource (RFC 8707) | Rails `POST /api/v1/internal/oauth/introspect` (cached in Redis), then `aud` and tool scopes |
| MCP → Rails API v2 | short-lived API token from `POST /api/v1/internal/oauth/exchange` (RFC 8693, cached in memory) | same as any API v2 client: token scopes, then Pundit as the user; v2 never accepts MCP-audience tokens |
| http-gate / ssh-gate / MCP / Gitaly / hooks → Rails `/api/v1/internal/*` | internal HMAC signature | signature, timestamp and nonce (`Api::V1::Internal::BaseController`) |
| http-gate → lfsd (LFS Batch API under `/internal/repos/<repos.id>/…`) | internal HMAC signature | signature only — the gate already authorized the user; the repository id in the signed path is how lfsd is told the repository |
| ssh-gate → lfsd (`GET /internal/transfer/<repos.id>`, HTTP Upgrade) | internal HMAC signature | signature only, then the connection switches to `git-lfs-transfer` |
| Rails → lfsd (`/admin/repos/<repos.id>/...`: LFS files page, object download, unlinking on repository deletion; `/admin/repo-links…`: the legacy backfill) | internal HMAC signature | signature only — Rails checked repository read access |
| MCP → Rails `/api/v2` | the user's MCP token **plus** the internal HMAC signature | both: an MCP token is refused on `/api/v2` without the signature, so a leaked one is useless outside MCP |
| Rails / gates / Sidekiq → Gitaly | Gitaly v2 auth token (HMAC over a timestamp, same secret) | token validity and age |
| Git client → object storage (S3 / MinIO) | pre-signed URL handed out by lfsd in the batch response (or a 307) | the URL signature and expiry, nothing else |

### The internal signature

`golang/auth` (`internalauth`) on the Go side and `Gitskiff::Auth::InternalSigner`
/ `InternalSignature` on the Rails side implement the same scheme:

```
X-Internal-Timestamp: unix seconds
X-Internal-Nonce:     random hex
X-Internal-Signature: hex HMAC-SHA256(secret,
                        METHOD \n REQUEST_URI \n TIMESTAMP \n NONCE \n hex SHA-256(body))
```

- The path **and query** are signed, so a signed request cannot be redirected
  to another repository or operation.
- The timestamp must be within the clock-skew window and each nonce is
  claimed once in Redis (`internal_api_nonce:` prefix), so a captured request
  cannot be replayed.
- lfsd signs nothing and calls nothing; it only verifies. Batch and verify
  requests sign their JSON body; object `PUT` / `GET` sign an empty body so
  multi-gigabyte objects stream through http-gate without being buffered —
  their content is pinned by the oid (its SHA-256) and size, which lfsd (or
  the storage, via `x-amz-checksum-sha256`) checks.
- Only `/healthz` on lfsd is unsigned. Anything that reaches lfsd without
  going through a gate (or Rails) gets `401`.
- A repository is named to lfsd by its `repos.id`, in the signed path
  (`/internal/repos/<rid>/…`, `/internal/transfer/<rid>`), and lfsd keys its
  object links by that id: neither a team or repository rename nor a
  transfer changes what the LFS files page lists or a clone hands out.
  Deleting a repository unlinks its objects (`Lfsd::UnlinkRepoJob`).

### Why the gates authorize and the backends do not

- **One permission chain.** HTTPS git, SSH git and both LFS transports end in
  the same `GitApi::AccessService` call, so team rules (HTTPS / SSH
  switches), repository visibility, blocked users, deploy keys, token scopes
  and read-only roles apply identically. There is no LFS-specific
  authorization endpoint or credential.
- **No user credentials past the edge.** Gitaly and lfsd never see a password,
  PAT or SSH key; a compromised backend cannot replay user credentials, and a
  backend reachable by mistake refuses everything that is not signed.
- **Single secret, single rotation.** Rotating `GITSKIFF_INTERNAL_TOKEN`
  (restart all components together) rotates every internal hop at once.

### Errors at the edge

http-gate answers git requests with the git error format and LFS requests in
the LFS format (`application/vnd.git-lfs+json`, `{"message": ...}`). A `401`
carries `WWW-Authenticate` (and `LFS-Authenticate` for LFS) with the Basic
realm, so git and git-lfs ask their credential helper and retry.

## Go services (golang/)

Everything under `golang/` is Go **1.27+** (the minimum for all five service
modules; bump it in the module `go.mod` files, `golang/build-all.sh` and
`docker/Dockerfile.go-base` together). The tree holds five services plus two
shared modules:

| Module | Kind | Notes |
|--------|------|-------|
| `golang/gitaly` | service | Fork of GitLab's Gitaly (gRPC); runs the git CLI |
| `golang/git-gate` | service | `http-gate` + `ssh-gate`, the Git protocol gateways |
| `golang/git-hook` | service | pushguard server-side hooks; CGO (git2go / libgit2, built with cmake) |
| `golang/git-lfs` | service | `lfsd`, the LFS server (fork of git-lfs-server) |
| `golang/mcp` | service | `gitskiff-mcp`, the MCP server for AI agents |
| `golang/auth` | shared | `gitskiff.dev/internalauth` — HMAC signing/verification for `/api/v1/internal/*` |
| `golang/common` | shared | `gitskiff.dev/common` — shared Redis helpers |

The service modules wire the shared ones in through local `replace`
directives in their `go.mod` (`../auth`, `../common`); there is no published
module. Everything except `git-hook` builds with `CGO_ENABLED=0` (static
binaries); `git-hook` needs a C toolchain and cmake for libgit2.

How the Go side integrates with Rails — the only three contracts:

1. **Machine API v1, internal (HMAC)** — the gates, Gitaly, the hooks and MCP call
   `/api/v1/internal/*` signed with `GITSKIFF_INTERNAL_TOKEN` (`golang/auth`);
   user tokens are never accepted there. The same signature is the only
   credential lfsd accepts (from the gates and Rails).
2. **Gitaly gRPC** — Rails and the gates talk to Gitaly over gRPC, also
   HMAC-authenticated with the same token.
3. **Push receipts** — Gitaly sends complete changes to Rails `/post_receive`;
   Rails persists a recovery receipt and enqueues a standard ActiveJob. Go
   hooks do not access Sidekiq Redis. See [post_receive.md](git/post_receive.md).

Build and lint (see [development.md](operations/development.md) for the full local
workflow):

```shell
golang/build-all.sh    # build everything, with toolchain / proxy preflight
golang/lint.sh         # gofmt + go vet + golangci-lint for every module
```

Each module also builds on its own (`make` / `make build` inside it) and has
its own `_build/` output, gitignored. Docker images are built from the same
sources with the shared `gitskiff/go-base` toolchain image
(`docker/Dockerfile.go-base`); see [deployment.md](operations/deployment.md). `bin/dev`
runs the Go services from those images (`bin/dev-go build`, the same `:dev`
images as the Docker stack) rather than from the native builds, which only
`bin/test` runs — so the development stack sees the same Linux userland as a
deployment.

## Stack

| Item               | Specification                                                        |
| ------------------ | -------------------------------------------------------------------- |
| Language           | Ruby **4.0.10**, Go **1.27**+                                         |
| Framework          | Rails **8.1.4.1**                                                      |
| Database           | PostgreSQL 18                                                        |
| Cache / Queue      | Redis + Sidekiq                                                      |
| Git backend        | GitLab Gitaly (reused in `golang/gitaly`)                            |
| Git access gateway | Go (`golang/git-gate`), adapted with reference to GitLab Shell       |
| Git LFS server     | Go (`golang/git-lfs`, `lfsd`), forked from Joe Chen's git-lfs-server |
| Server-side hooks  | Go (`golang/git-hook`), inspired by GitLab/Gitaly's hook flow        |
| Auth               | Devise + Doorkeeper (OAuth 2.1) + Pundit                             |
| API serialization  | Alba 3.x (v2 API)                                                    |
| Frontend           | Rails Views + Turbo + Stimulus + Tailwind CSS                        |

The provenance of each component is listed in [attribution.md](attribution.md).
