# GitSkiff

GitSkiff is a self-hosted Git collaboration platform — repositories, pull
requests, tickets, sprints and a knowledge base in one system — built with Ruby
on Rails and Go and independently developed by its author. It uses GitLab's
Gitaly as its repository backend and reuses a few Git-layer modules from GitLab
CE (see [Origins and Attribution](#origins-and-attribution)).

GitSkiff is under active development. It should not yet be considered a
drop-in replacement for mature forges such as GitLab, Gitea or Gogs.

---

## Engineering Highlights

- **Clear service boundaries** — Rails owns the product and every permission
  decision; Go services own the Git SSH/HTTP gateways, LFS, server-side hooks
  and MCP; Gitaly is the only component that touches repositories. The Go
  services call Rails through an HMAC-signed internal API that never accepts
  user tokens. → [Architecture](docs/architecture.md)
- **Server-side push policies** — pushguard hooks, run by `git receive-pack`,
  enforce protected and read-only refs, commit and path rules and large-object
  limits, then hand post-receive events to Sidekiq.
  → [Architecture](docs/architecture.md)
- **Dynamic-schema ticket system** — per-type fields with typed value storage,
  immutable field identity and preloading rules for list queries.
  → [Ticket system](docs/ticket_system.md)
- **One event bus for every notification** — a declared event registry,
  recipient fan-out, presenters and per-channel delivery (inbox, email,
  webhooks), with the webhook body kept as a versioned public contract.
  → [Event bus](docs/event_bus_design.md), [Webhooks v1](docs/webhooks.md)
- **Spec-checked public API** — a hand-written OpenAPI spec for REST API v2,
  checked against the routes and required scopes, and validated by its own
  end-to-end suite; personal access tokens and an OAuth 2.1 server. → [API design](docs/api_design.md), [Testing](docs/testing.md)
- **AI agents as first-class clients** — a Go MCP server acting as an OAuth
  resource server; every tool call becomes an API v2 request with the user's
  own permissions. → [MCP server](docs/mcp_server.md)
- **One permission scale** — a five-tier access level that team roles, direct
  repo members, visibility and branch protection all resolve to, through a
  single memoized entry point. → [Repo permissions](docs/repo_permissions.md)
- **Operational depth** — why Gitaly drives the git CLI, Praefect HA, and a
  Docker deployment of self-built images of about 1.2 GB with measured memory
  sizing. → [Gitaly and git CLI](docs/gitaly_git_cli.md),
  [Gitaly HA](docs/gitaly_ha.md), [Hardware](docs/hardware.md),
  [Docker](docker/readme.md)

---

## Architecture

```mermaid
flowchart LR
    clients["Browser / API v2 / AI agents (MCP)<br/>git over HTTP / SSH, git-lfs"]
    nginx["nginx"]
    rails["Rails / Puma + Sidekiq<br/>Web UI, API v2, OAuth 2.1"]
    gates["git-gate<br/>(http-gate, ssh-gate)"]
    lfsd["lfsd"]
    mcp["gitskiff-mcp"]
    gitaly["Gitaly"]
    hook["pushguard hooks"]
    data[("PostgreSQL, Redis,<br/>repositories, object storage")]

    clients --> nginx
    nginx --> rails
    nginx --> gates
    nginx --> lfsd
    nginx --> mcp
    gates -- "authorize (HMAC)" --> rails
    lfsd -- "authorize (HMAC)" --> rails
    mcp -- "API v2" --> rails
    gates -- "gRPC" --> gitaly
    rails -- "gRPC" --> gitaly
    gitaly -- "receive-pack" --> hook
    hook -- "push policies" --> rails
    rails --> data
    gitaly --> data
    lfsd --> data
```

The detailed diagram, component table and stack are in
[docs/architecture.md](docs/architecture.md).

---

## Quick Start

The app is browsed at `https://gitskiff.com` (the `GITSKIFF_HOST` in `.env`),
served by a dev nginx container on ports 80 and 443 that forwards to the local
processes. Map the name to your machine and create its certificate once:

```shell
echo '127.0.0.1       gitskiff.com' | sudo tee -a /etc/hosts

mkcert -install
mkdir -p docker/nginx/dev/certs
mkcert -cert-file docker/nginx/dev/certs/gitskiff.com.pem \
       -key-file  docker/nginx/dev/certs/gitskiff.com-key.pem \
       gitskiff.com localhost 127.0.0.1
```

Then configure, build the Go services and start:

```shell
bundle install
cp .env.example .env    # fill in the database role; see docs/development.md
cp config/environments/development.rb.example config/environments/development.rb
source .env && mkdir -p "$GITSKIFF_REPOS_PATH" "$MINIO_DATA_PATH" "$GITALY_LOG_DIR"

(cd golang/gitaly   && make)
(cd golang/git-gate && make build)
(cd golang/git-lfs  && make build)
(cd golang/mcp      && make build)
(cd golang/git-hook && make build && make hookd PREFIX=_build && mkdir -p _build/logs _build/config)

bin/rails db:migrate
bin/dev                 # then open https://gitskiff.com
```

Docker (or OrbStack) must be running and ports 80 / 443 free. On an empty
database `db:migrate` creates the database, loads the schema and runs the
install seeds (`seeder:install`), which create the super-admin account:

| Username | Email | Initial password |
|----------|-------|------------------|
| `administrator` | `admin@gitskiff.com` | `gitskiff123` |

The demo members created by `bin/rails seeder:demo` (`demo-alice`, `demo-bob`,
`demo-carol`) use the same initial password.

> **Change the password at the first sign-in.** The initial password is public,
> so every seeded account is forced to choose its own password before it can
> use the site. Sign in as `administrator` and change it before the instance is
> reachable by anyone else. `ADMIN_USERNAME` / `ADMIN_EMAIL` override the admin
> username and email.

Full setup (prerequisites, configuration files, processes):
[docs/development.md](docs/development.md). Docker deployment:
[docker/readme.md](docker/readme.md).

---

## Product Scope

GitSkiff targets engineering organizations that want code, tickets, sprints
and documentation in one self-hosted system with one set of accounts and
permissions, instead of integrating a Git host, an issue tracker and a wiki —
and that want AI agents to work across all of it without the data leaving
their servers. Ticket types, fields, states and team templates adapt to each
team's own workflow.

There is no built-in limit on the number of users or teams: the stateless
Rails, Sidekiq and Go services scale out horizontally, and Gitaly scales with
Praefect ([Gitaly HA](docs/gitaly_ha.md)), so the capacity of an instance —
from a single team to thousands of concurrent users — is set by the hardware
it runs on ([hardware requirements](docs/hardware.md)).

It is not the right fit for teams content with hosted SaaS, for minimal
hardware (a single-binary forge such as Gitea is lighter, see
[hardware requirements](docs/hardware.md)), or for organizations that depend
on the breadth of GitLab, Jira or Confluence.

---

## Origins and Attribution

The Rails application, the ticket, sprint, knowledge-base and notification
systems, API v2 and the MCP server are original work. Gitaly
(`golang/gitaly`) and the LFS server (`golang/git-lfs`) are forks of MIT-licensed
upstream projects; the Git gateways and hooks are adapted with reference to
GitLab Shell and GitLab's hook flow; a few Git-layer Rails modules
(`lib/git_object/`, `lib/gitaly_client/`, `app/git/`) are derived
from GitLab CE. The per-component list is in
[docs/attribution.md](docs/attribution.md).

---

## Documentation

| Topic                                                 | Document                                             |
| ----------------------------------------------------- | ---------------------------------------------------- |
| Architecture, components and stack                    | [docs/architecture.md](docs/architecture.md)         |
| Origins and attribution                               | [docs/attribution.md](docs/attribution.md)           |
| Hardware requirements                                 | [docs/hardware.md](docs/hardware.md)                 |
| Local development                                     | [docs/development.md](docs/development.md)           |
| Docker deployment                                     | [docker/readme.md](docker/readme.md)                 |
| Frontend (Hotwire, layouts, editor, assets, icons)    | [docs/frontend.md](docs/frontend.md)                 |
| API design (v2 public, internal)                      | [docs/api_design.md](docs/api_design.md)             |
| MCP server                                            | [docs/mcp_server.md](docs/mcp_server.md)             |
| Event bus (notifications: inbox, email, webhooks, IM) | [docs/event_bus_design.md](docs/event_bus_design.md) |
| Webhook payload v1 (receiver contract)                | [docs/webhooks.md](docs/webhooks.md)                 |
| Ticket system (dynamic fields)                        | [docs/ticket_system.md](docs/ticket_system.md)       |
| Repo permissions                                      | [docs/repo_permissions.md](docs/repo_permissions.md) |
| Gitaly and the git CLI                                | [docs/gitaly_git_cli.md](docs/gitaly_git_cli.md)     |
| Gitaly HA with Praefect                               | [docs/gitaly_ha.md](docs/gitaly_ha.md)               |
| Testing (unit, API v2 e2e, MCP e2e, mail e2e)         | [docs/testing.md](docs/testing.md)                   |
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
