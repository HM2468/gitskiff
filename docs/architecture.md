# Architecture

GitSkiff splits the forge along one line: Rails owns the product (users, teams,
repos, permissions and every collaboration workflow), Go services own the Git
and AI-facing protocols, and Gitaly is the only component that touches
repositories on disk.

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
        puma["Rails / Puma :3000<br/>Web UI, API v2, OAuth 2.1,<br/>/api/internal (HMAC)"]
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
    http -- "info/refs, git-upload-pack,<br/>git-receive-pack" --> httpgate
    http -- "/owner/repo.git/info/lfs/" --> lfsd
    http -- "/mcp" --> mcp
    stream --> sshgate

    httpgate -- "authorize" --> puma
    sshgate -- "authorize, keys,<br/>LFS token" --> puma
    lfsd -- "/api/internal/lfs/authorize" --> puma
    mcp -- "signed /api/v2,<br/>token introspect" --> puma

    httpgate -- "gRPC stream" --> gitaly
    sshgate -- "gRPC stream" --> gitaly
    puma -- "gRPC" --> gitaly
    gitaly --> repos
    repos -- "receive-pack runs" --> hook
    hook -- "push policies" --> puma
    hook -- "post-receive events" --> redis

    puma --> pg
    puma --> redis
    sidekiq --> redis
    sidekiq --> pg
    sidekiq -- "gRPC" --> gitaly
    lfsd --> pg
    lfsd --> objects
```

nginx is the only public entry point and routes by path: Git smart HTTP goes
to `http-gate`, Git LFS to `lfsd`, `/mcp` to the MCP server and everything else
(web UI, API v2, Action Cable) to Rails. The SSH port is a TCP stream proxied
to `ssh-gate`.

## Components

| Component                | Source            | Role                                                                                                                                                                                                     |
| ------------------------ | ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Rails application        | app root          | Owns users, teams, repos, permissions and all collaboration workflows; serves the web UI, API v2 and the OAuth 2.1 server; exposes `/api/internal/*` (HMAC-signed) to the Go services                    |
| Sidekiq                  | app root          | Asynchronous jobs: post-receive processing, event bus delivery (mail, webhooks), maintenance                                                                                                             |
| `http-gate` / `ssh-gate` | `golang/git-gate` | Git protocol gateways: authenticate and authorize each request through Rails, then stream `upload-pack` / `receive-pack` to Gitaly over gRPC; `ssh-gate` also bridges Git LFS over SSH (`git-lfs-transfer`, git-lfs 3.0+) to lfsd |
| Gitaly                   | `golang/gitaly`   | Git RPC server; the only component that touches repositories on disk, by running the git CLI                                                                                                             |
| pushguard hooks          | `golang/git-hook` | Server-side hooks run by `git receive-pack`: check push policies with Rails, then enqueue post-receive events for Sidekiq                                                                                |
| `lfsd`                   | `golang/git-lfs`  | Git LFS batch / transfer API; metadata in PostgreSQL, objects on the filesystem or S3; authorizes through Rails                                                                                          |
| `gitskiff-mcp`           | `golang/mcp`      | MCP server for AI agents; an OAuth resource server; every tool call becomes a Rails `/api/v2` request on the user's behalf                                                                               |

In the Docker deployment, Rails, Sidekiq, Gitaly and the gates run in one
`rails` container (ports above are the defaults; in development SSH listens on
`:2222` and `ssh-gate` on `:3002`). See [deployment.md](deployment.md).

Related design notes: [why Gitaly shells out to the git CLI](gitaly_git_cli.md),
[Gitaly HA with Praefect](gitaly_ha.md), [MCP server](mcp_server.md),
[API design](api_design.md).

## Go services (golang/)

Everything under `golang/` is Go **1.26+** (the minimum for all five service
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
| `golang/auth` | shared | `gitskiff.dev/internalauth` — HMAC signing/verification for `/api/internal/*` |
| `golang/common` | shared | `gitskiff.dev/common` — shared Redis helpers |

The service modules wire the shared ones in through local `replace`
directives in their `go.mod` (`../auth`, `../common`); there is no published
module. Everything except `git-hook` builds with `CGO_ENABLED=0` (static
binaries); `git-hook` needs a C toolchain and cmake for libgit2.

How the Go side integrates with Rails — the only three contracts:

1. **Internal API (HMAC)** — gates, lfsd and the hooks call `/api/internal/*`
   signed with `GITSKIFF_INTERNAL_TOKEN` (`golang/auth`); user tokens are
   never accepted there.
2. **Gitaly gRPC** — Rails and the gates talk to Gitaly over gRPC, also
   HMAC-authenticated with the same token.
3. **Redis** — the post-receive hooks enqueue jobs on the same Sidekiq Redis
   Rails consumes.

Build and lint (see [development.md](development.md) for the full local
workflow):

```shell
golang/build-all.sh    # build everything, with toolchain / proxy preflight
golang/lint.sh         # gofmt + go vet + golangci-lint for every module
```

Each module also builds on its own (`make` / `make build` inside it) and has
its own `_build/` output, gitignored. Docker images are built from the same
sources with the shared `gitskiff/go-base` toolchain image
(`docker/Dockerfile.go-base`); see [deployment.md](deployment.md).

## Stack

| Item               | Specification                                                        |
| ------------------ | -------------------------------------------------------------------- |
| Language           | Ruby **4.0.2**, Go **1.26**+                                         |
| Framework          | Rails **8.1.4**                                                      |
| Database           | PostgreSQL 14                                                        |
| Cache / Queue      | Redis + Sidekiq                                                      |
| Git backend        | GitLab Gitaly (reused in `golang/gitaly`)                            |
| Git access gateway | Go (`golang/git-gate`), adapted with reference to GitLab Shell       |
| Git LFS server     | Go (`golang/git-lfs`, `lfsd`), forked from Joe Chen's git-lfs-server |
| Server-side hooks  | Go (`golang/git-hook`), inspired by GitLab/Gitaly's hook flow        |
| Auth               | Devise + Doorkeeper (OAuth 2.1) + Pundit                             |
| API serialization  | Alba 3.x (v2 API)                                                    |
| Frontend           | Rails Views + Turbo + Stimulus + Tailwind CSS                        |

The provenance of each component is listed in [attribution.md](attribution.md).
