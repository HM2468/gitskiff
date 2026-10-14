# GitSkiff

GitSkiff is a self-hosted Git collaboration platform built with Ruby on Rails
and Go, independently developed by its author. It uses GitLab's Gitaly as its
repository backend and reuses a few Git-layer modules from GitLab CE (see
[Origins and Attribution](#origins-and-attribution)).

The project focuses on repository management, code review and adaptable team
workflows without attempting to reproduce every feature of a full GitLab
installation. It is also an independent engineering project exploring the
integration of a modern Rails application with Go services and production-grade
Git infrastructure.

**Version**: 5.3.3

## Project Goals

- Provide a practical, self-hosted environment for Git repositories, pull
  requests, tickets, teams, sprints and knowledge sharing.
- Keep product and workflow development in Rails while delegating Git storage
  and data-intensive repository operations to Gitaly.
- Maintain clear service boundaries around Git SSH/HTTP access, authorization,
  server-side hooks and large-file storage.
- Serve as a transparent, inspectable engineering project rather than claiming
  that all underlying Git infrastructure was written from scratch.

GitSkiff is currently under active development. It should not yet be considered
a drop-in replacement for mature forges such as GitLab, Gitea or Gogs.

---

## Architecture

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

| Component                | Source            | Role                                                                                                                                                                                                     |
| ------------------------ | ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Rails application        | app root          | Owns users, teams, repos, permissions and all collaboration workflows; serves the web UI, API v2 and the OAuth 2.1 server; exposes `/api/internal/*` (HMAC-signed) to the Go services                    |
| Sidekiq                  | app root          | Asynchronous jobs: post-receive processing, event bus delivery (mail, webhooks), maintenance                                                                                                             |
| `http-gate` / `ssh-gate` | `golang/git-gate` | Git protocol gateways: authenticate and authorize each request through Rails, then stream `upload-pack` / `receive-pack` to Gitaly over gRPC; `ssh-gate` also issues LFS tokens (`git-lfs-authenticate`) |
| Gitaly                   | `golang/gitaly`   | Git RPC server; the only component that touches repositories on disk, by running the git CLI                                                                                                             |
| pushguard hooks          | `golang/git-hook` | Server-side hooks run by `git receive-pack`: check push policies with Rails, then enqueue post-receive events for Sidekiq                                                                                |
| `lfsd`                   | `golang/git-lfs`  | Git LFS batch / transfer API; metadata in PostgreSQL, objects on the filesystem or S3; authorizes through Rails                                                                                          |
| `gitskiff-mcp`           | `golang/mcp`      | MCP server for AI agents; an OAuth resource server; every tool call becomes a Rails `/api/v2` request on the user's behalf                                                                               |

In the Docker deployment, Rails, Sidekiq, Gitaly and the gates run in one
`rails` container (ports above are the defaults; in development SSH listens on
`:2222` and `ssh-gate` on `:3002`). See [docker/readme.md](docker/readme.md).

---

## Origins and Attribution

GitSkiff combines original work, substantial adaptations and reused upstream
components. The provenance of these parts is documented explicitly:

| Component         | Origin                                                                                                                       | GitSkiff work                                                                                                                                                                                                                                                                                                                      |
| ----------------- | ---------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Rails application | Original GitSkiff development by the author                                                                                  | Product design, data model and application code: repos and pull requests, ticket system with dynamic fields, sprints, knowledge base, teams and repo permissions, event bus notifications, API v2 with OpenAPI, OAuth 2.1, admin panel and the Turbo/Stimulus UI. A few Git-layer modules are derived from GitLab CE, listed below |
| `golang/gitaly`   | Forked from [GitLab Gitaly](https://gitlab.com/gitlab-org/gitaly) 15.x (MIT, © GitLab B.V.)                                  | GitSkiff module/install integration, configuration and targeted operational customizations                                                                                                                                                                                                                                         |
| `golang/git-lfs`  | Forked from [git-lfs-server](https://github.com/unknwon/git-lfs-server) by Joe Chen, commit `a05d57b` (MIT, © 2026 Joe Chen) | GitSkiff forge authorization via the Rails internal API, SSH `git-lfs-authenticate` shared tokens, admin object-list API, storage/config rework                                                                                                                                                                                    |
| `golang/git-gate` | Adapted with reference to [GitLab Shell](https://gitlab.com/gitlab-org/gitlab-shell) and GitLab's Git access flow            | Separate SSH and Smart HTTP gateways, GitSkiff authorization integration, Gitaly streaming, LFS authentication and deployment simplification                                                                                                                                                                                       |
| `golang/git-hook` | Inspired by GitLab/Gitaly's server-side hook architecture                                                                    | GitSkiff-specific push authorization, protected/read-only policies, commit and path validation, large-object checks and Sidekiq event delivery                                                                                                                                                                                     |

GitLab does provide its own server-side hook implementation. In modern GitLab,
Gitaly's `gitaly-hooks` binary is the Git hook entry point for `pre-receive`,
`update`, `post-receive` and `reference-transaction`; it forwards hook execution
to Gitaly's HookService and GitLab's internal authorization flow. GitSkiff's
`golang/git-hook` is a separate implementation for GitSkiff-specific policies
and events—it is not presented as the upstream GitLab hook implementation.

### Code derived from GitLab CE

The following parts of the Rails application are derived from the open-source
[GitLab Community Edition](https://gitlab.com/gitlab-org/gitlab-foss) (MIT,
© GitLab Inc.), renamed and adapted to GitSkiff. They cover the Git-facing
layer; the rest of the application is GitSkiff's own code.

| Path                                                                                            | Derived from                                      | Purpose                                                                                 |
| ----------------------------------------------------------------------------------------------- | ------------------------------------------------- | --------------------------------------------------------------------------------------- |
| `lib/git_object/`                                                                               | GitLab `lib/gitlab/git/`                          | Git object wrappers over Gitaly (repository, commit, blob, tree, diff, conflict, blame) |
| `lib/gitaly_client/`                                                                            | GitLab `lib/gitlab/gitaly_client/`                | Gitaly gRPC client services                                                             |
| `app/git/diff/`, `app/git/conflict/`                                                            | GitLab `lib/gitlab/diff/`, `lib/gitlab/conflict/` | Diff parsing, highlighting, positions and conflict files                                |
| `lib/banzai/`                                                                                   | GitLab Banzai                                     | Markdown rendering filter pipelines                                                     |
| `lib/rouge/formatters/`, `lib/extracts_path.rb`                                                 | GitLab                                            | Syntax-highlight formatters, ref/path extraction from URLs                              |
| Some helpers in `lib/gitskiff/` (e.g. encoding, GPG, URL blocker, path regex, repository cache) | GitLab `lib/gitlab/`                              | Shared Git and request utilities                                                        |

Each upstream component remains subject to its respective license and copyright
notices, kept in the component's `LICENSE` file (`golang/gitaly/LICENSE`,
`golang/git-lfs/LICENSE`). See the component READMEs and repository history for
the upstream versions and GitSkiff changes.

---

## Stack

| Item               | Specification                                                        |
| ------------------ | -------------------------------------------------------------------- |
| Language           | Ruby **4.0.2** (RVM)                                                 |
| Framework          | Rails **8.1.3**                                                      |
| Database           | PostgreSQL 14                                                        |
| Cache / Queue      | Redis + Sidekiq                                                      |
| Git backend        | GitLab Gitaly (reused in `golang/gitaly`)                            |
| Git access gateway | Go (`golang/git-gate`), adapted with reference to GitLab Shell       |
| Git LFS server     | Go (`golang/git-lfs`, `lfsd`), forked from Joe Chen's git-lfs-server |
| Server-side hooks  | Go (`golang/git-hook`), inspired by GitLab/Gitaly's hook flow        |
| Auth               | Devise + Doorkeeper (OAuth2)                                         |
| API serialization  | Alba 3.x (v2 API)                                                    |
| Frontend           | Rails Views + Turbo + Stimulus                                       |

---

## Hardware Requirements

GitSkiff trades memory for development speed: the Rails application is the
largest consumer, while the Go services (gitaly, git-gate, lfsd, mcp) stay
small. Plan memory around the number of Puma workers.

| Deployment | CPU | Memory | Rails sizing (`docker/config.yml` `sizing`) | Suits |
| ---------- | --- | ------ | ------------------------------------------- | ----- |
| Minimum | 2 cores | 4 GB | `web_concurrency: 1`, `rails_max_threads: 2`, `sidekiq_concurrency: 2` | evaluation, a few users |
| Recommended | 4 cores | 8 GB | defaults: 4 workers × 5 threads, Sidekiq 10 | teams up to ~100 active users |
| Large | 8+ cores | 16 GB+ | `web_concurrency` ≈ cores; PostgreSQL on its own host | several hundred users, CI traffic |

Memory per component, measured idle with the default sizing:

| Component | Memory | Notes |
| --------- | ------ | ----- |
| Puma (per worker) | 200–300 MB | grows with traffic; budget ~400 MB per worker |
| Sidekiq | ~220 MB | one process, `sidekiq_concurrency` threads |
| gitaly | ~50 MB | plus one short-lived `git` process per operation; large repositories and many concurrent clones need more |
| git-gate, lfsd, mcp, nginx, Redis | < 10 MB each | |
| MinIO (bundled) | ~100 MB | |
| PostgreSQL (bundled) | 200 MB+ | depends on `shared_buffers` and connections |

Disk: the repositories (`DATA_DIR/repositories`) take about their size on a
developer machine, plus room for housekeeping (repacks temporarily need up to
the size of the repository being repacked). LFS objects and attachments live
in the object storage; the PostgreSQL database is small by comparison. Use
SSD storage for the repositories and the database.

Container images (built from source): about 1.2 GB in total.

---

## Quick Start

```shell
bundle install
cp .env.example .env
cp config/environments/development.rb.example config/environments/development.rb
bin/rails db:create db:schema:load
bin/dev
```

Full setup (prerequisites, configuration files, processes): [docs/development.md](docs/development.md).

---

## Documentation

| Topic                                                 | Document                                             |
| ----------------------------------------------------- | ---------------------------------------------------- |
| Local development                                     | [docs/development.md](docs/development.md)           |
| API design (v2 public, internal)                      | [docs/api_design.md](docs/api_design.md)             |
| Event bus (notifications: inbox, email, webhooks, IM) | [docs/event_bus_design.md](docs/event_bus_design.md) |
| Webhook payload v1 (receiver contract)                | [docs/webhooks.md](docs/webhooks.md)                 |
| Testing (unit, API v2 e2e, mail e2e)                  | [docs/testing.md](docs/testing.md)                   |
| Ticket system (dynamic fields)                        | [docs/ticket-system.md](docs/ticket-system.md)       |
| Repo permissions                                      | [docs/repo-permissions.md](docs/repo-permissions.md) |
| Docker deployment                                     | [docker/readme.md](docker/readme.md)                 |
| Coding conventions                                    | [CLAUDE.md](CLAUDE.md)                               |

---

## License

GitSkiff is **source-available** under the
[PolyForm Shield License 1.0.0](LICENSE). It is free to use, but it is not an
OSI-approved open-source license: you may not use GitSkiff to build a product
or service that competes with it.

| Use                                                                        | Allowed |
| -------------------------------------------------------------------------- | ------- |
| Self-host GitSkiff for yourself, your team or your company, free of charge | Yes     |
| Use it internally to develop your own (even commercial) products           | Yes     |
| Modify the code and share it, including public forks                       | Yes     |
| Sell GitSkiff or a modified version, or bundle it into a paid product      | No      |
| Offer GitSkiff or a modified version as a hosted service, paid or free     | No      |

For commercial licensing beyond these terms, contact the author.

Third-party components (Gitaly, git-lfs-server and vendored files)
keep their original licenses; see [NOTICE](NOTICE).
