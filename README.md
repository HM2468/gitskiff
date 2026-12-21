# GitSkiff

GitSkiff is a self-hosted Git collaboration platform — repositories, pull
requests, tickets, sprints and a knowledge base in one system — built with Ruby
on Rails and Go and independently developed by its author. It uses GitLab's
Gitaly as its repository backend, and its Git-facing Rails layer is derived
from GitLab CE (see [Origins and Attribution](#origins-and-attribution)).

GitSkiff is under active development. It should not yet be considered a
drop-in replacement for mature forges such as GitLab, Gitea or Gogs.

---

## Why GitSkiff

**A compact Git forge you extend yourself, by describing what you need to an
AI coding agent.** GitLab and Gitea are products you configure; GitSkiff is a
codebase you are expected to change, and small enough that a team member with
an AI agent can land a small customization in an afternoon. Everything that
makes that safe for an AI agent is part of the project:

- **Feature-dense, small enough to understand** — the whole product —
  repositories, pull requests, typed tickets, sprints, knowledge base, CI
  gates, OAuth and the MCP server — is about 70k lines of Ruby (`app/`,
  `lib/`) plus 15k of Go for the gateways, LFS, hooks and MCP; Gitaly is
  reused as is. An agent can read the part it is changing, not guess at it.
- **Rules written where agents read them** — [CLAUDE.md](CLAUDE.md) states
  the conventions as hard rules (i18n, icons, pagination, dialogs, control
  heights, migrations), and each subsystem has a design document to read
  before touching it ([API](docs/api_design.md), [tickets](docs/ticket_system.md),
  [event bus](docs/event_bus_design.md), [permissions](docs/repo_permissions.md)).
- **Checks, not just docs** — `bin/test` runs about 1,200 tests on the
  real stack (Gitaly, both gates, lfsd, MinIO, real `git` and `git-lfs`
  clients); `api:docs:check` keeps the OpenAPI spec in step with the routes;
  `features:check` maps every feature to the tests that cover it
  ([features.md](docs/features.md)), so gaps are listed rather than hidden.
- **Few places to get security wrong** — Rails makes every permission
  decision; the Go services hold no permission data and trust only one
  HMAC-signed internal channel; every notification goes through one event
  bus. A new feature has fixed places to plug into
  ([authentication between components](docs/architecture.md#authentication-between-components)).
- **Built-in collaboration to extend** — tickets with per-type fields and
  states, sprints with backlog planning and a team knowledge base sit next to
  the repositories, with one set of accounts, roles and templates.
- **AI agents as users too** — the MCP server lets agents work on code,
  tickets, sprints and documents with the user's own permissions.

### When the hosted free tier runs out

Teams with large artifacts — game assets, ML models, PCB layouts — are the
first to outgrow a hosted plan: LFS storage and bandwidth are metered by the
gigabyte, build minutes by the month, and every clone of a fat repository
spends quota. Self-hosting GitSkiff replaces that recurring bill with one
fixed-cost server:

- **LFS at storage cost** — large files go to your own S3 / MinIO bucket
  through the built-in LFS server; no per-GB quota, no metered bandwidth.
- **Build minutes nobody counts** — CI runs on your own executors; GitSkiff
  signs the trigger webhook and enforces the results as merge gates, but the
  builds are yours, at full speed.
- **Everything stays on your hardware** — repositories, tickets, sprints,
  docs and LFS objects on machines you own, starting at a ~4 GB host
  ([hardware](docs/hardware.md)) and scaling with Praefect later.

### Compared with GitHub, Gitea and GitLab

|                         | GitSkiff | GitHub.com | Gitea | GitLab CE / EE |
|-------------------------|----------|------------|-------|----------------|
| Codebase                | ~85k lines (Ruby + Go), one repository | hosted SaaS, closed source | Go monolith, several times larger | millions of lines, many services |
| Meant to be modified    | yes: conventions, design docs and checks written for agents | no — settings only | possible, but a fork drifts from a fast-moving upstream | impractical beyond configuration |
| Issue tracking          | typed tickets: per-type custom fields, states, priorities, parent / child tree | issues, labels, Projects | issues, labels, milestones, project boards | issues; epics, iterations, custom fields in paid tiers |
| Sprints / backlog       | built in | Projects iteration fields | — | iterations in paid tiers |
| Knowledge base          | team KB: folder tree, per-entry permissions, discussions, recycle bin, full-text search | wikis per repository | per-repository wiki | wikis per project / group |
| Large files (LFS)       | built-in LFS server into your own S3 / MinIO — storage at cost, unmetered | metered storage and bandwidth; 1 GB free, then paid data packs | self-hosted LFS storage | self-hosted object storage |
| Push policies           | pushguard: protected and read-only refs, commit, path and large-object rules | protected branches, rulesets | protected branches | push rules in paid tiers |
| Custom roles            | six-tier access scale, custom team roles | five repository roles; custom in Enterprise | fixed roles | custom roles in Ultimate |
| AI agent access         | built-in MCP server, OAuth 2.1 resource server | official MCP server | separate MCP project | newer, tier-dependent |
| Repository storage      | Gitaly, HA with Praefect | managed hosting | local disk, single process | Gitaly, HA with Praefect |
| CI/CD | signed webhook triggers, required-check merge gates; executors are your own hardware, no minute metering | Actions: monthly free minutes for private repos, metered beyond; self-hosted runners possible | Actions | built-in pipelines and runners |
| Package registry | — | Packages | packages | built in |
| Footprint               | ~4 GB minimum ([hardware](docs/hardware.md)) | — (hosted) | lightest: one binary | heaviest |
| Maturity                | in active development | mature | mature | mature |

GitHub.com's free tier fits while repositories are small and builds are
short; once LFS storage and build minutes turn into a recurring bill,
self-hosting turns them into a fixed cost. Choose Gitea for the smallest
footprint, GitLab for built-in CI/CD and the widest feature set. Choose
GitSkiff when you want code, tickets, sprints and docs in one self-hosted
system that your own team — and its AI agents — can reshape to fit the way it
works. See also [Product Scope](#product-scope).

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
- **CI checks with external executors** — signed webhook triggers, per-check
  callbacks, live PR results, reruns and required-check merge gates.
  → [CI/CD](docs/cicd_design.md), [Jenkins setup](docs/jenkins_ci.md)
- **Spec-checked public API** — a hand-written OpenAPI spec for REST API v2,
  checked against the routes and required scopes, and validated by its own
  end-to-end suite; personal access tokens and an OAuth 2.1 server. → [API design](docs/api_design.md), [Testing](docs/testing.md)
- **AI agents as first-class clients** — a Go MCP server acting as an OAuth
  resource server; every tool call becomes an API v2 request with the user's
  own permissions. → [MCP server](docs/mcp_server.md)
- **One permission scale** — a six-tier access level that team roles, direct
  repo members, visibility and branch protection all resolve to, through a
  single memoized entry point. → [Repo permissions](docs/repo_permissions.md)
- **Operational depth** — why Gitaly drives the git CLI, Praefect HA, and a
  Docker deployment of self-built images of about 1.2 GB with measured memory
  sizing. → [Gitaly and git CLI](docs/gitaly_git_cli.md),
  [Gitaly HA](docs/gitaly_ha.md), [Hardware](docs/hardware.md),
  [Deployment](docs/deployment.md)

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
    nginx --> mcp
    gates -- "authorize (HMAC)" --> rails
    gates -- "LFS (HMAC)" --> lfsd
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

There are two ways to run GitSkiff; both need **Docker (or OrbStack) running**.

### 1. Local development — `bin/dev`

Prepare once (details in [docs/development.md](docs/development.md)):

- **Free ports**: 80, 443, 22 and 2222 (nginx; 443 reserved for optional HTTPS), 3000 (Rails), 3001 / 3002 (git
  gates), 3005 (MCP), 3356 (LFS), 9999 (Gitaly), 9000 / 9001 (MinIO),
  1025 / 8025 (Mailpit), plus 5432 / 6379 for your local PostgreSQL and Redis.
- **Docker images**: `nginx:alpine`, `minio/minio`, `axllent/mailpit` (pulled
  on first start), plus the four Go images `bin/dev-go build` makes from this
  checkout (`gitaly`, `git-gate`, `lfsd`, `mcp`) — the same production images
  the Docker stack uses, so the Go services run as Linux binaries here too.
- **Toolchains**: Ruby 4.0.10 (rbenv, `.ruby-version`). Go 1.26.11 (the `go`
  directive of every `golang/*/go.mod`) is needed only for `bin/test`, whose
  integration stack runs natively built binaries (`golang/build-all.sh`
  verifies the Go version before building; see
  [docs/architecture.md](docs/architecture.md) "Go services").
- **Root `.env`**: `cp .env.example.dev .env` and fill in the database role and
  secrets, plus the one-time `/etc/hosts` setup. Use `GITSKIFF_PROTOCOL=http`;
  no TLS certificate is needed by default.

Then:

```shell
bundle install                      # Ruby dependencies
bin/dev-go build                    # Go images: gitaly, git-gate, lfsd, mcp (the first
                                    # gitaly build takes a few minutes)
bin/rails db:create db:schema:load  # the schema, from db/schema.rb
bin/rails db:seed                   # the preset seeds (db/seeds/)
bin/rails db:migrate                # ends with seeder:install on a new database:
                                    # the demo team, users, sprint, tickets, knowledge base
bin/dev                             # then open http://gitskiff.test
bin/rails setup:minio               # once, in a second terminal while bin/dev
                                    # runs: the MinIO buckets and their policies
```

`bin/dev` (foreman) starts the whole stack — Rails, Sidekiq and the Tailwind
watch natively; Gitaly, the Go gateways, LFS, MCP, MinIO, Mailpit and a dev
nginx in containers — and re-renders every service config from the `.tmpl`
templates on each start (the Go ones inside their image entrypoints). It
builds nothing itself: rerun `bundle install` / `bin/dev-go build <service>`
after pulling gem / Go changes; `bin/dev` refuses to start while a Go image
is missing.

For Claude MCP clients that require HTTPS, explicitly enable
[Local HTTPS](docs/development.md#local-https).

### 2. Docker Compose — complete local stack

Docker starts every service, including PostgreSQL, Redis, MinIO, and Mailpit;
no native Ruby or Go toolchain is needed. This is an alternative to `bin/dev`,
not an additional step. Add `gitskiff.test` and `storage.gitskiff.test` as
loopback hosts, then run from the repository root:

```shell
docker/build-dev.sh
docker/compose.sh dev up -d
```

Open **http://gitskiff.test**. See
[Docker development](docs/docker_development.md) for data, ports, local
credentials, rebuilds, and HTTPS/MCP considerations.

An optional local Jenkins stack for running the project's checks is
available with `docker/compose.sh dev --ci` (or `docker/compose.sh ci` next
to `bin/dev`); it is never started by default. See
[Jenkins CI](docs/jenkins_ci.md).

### 3. Docker Compose — customer deployment

Configure the customer's domain, external PostgreSQL/Redis, object storage,
and SMTP in `docker/config.yml`, using `docker/config.example.yml` as the
template. Set credentials, `DATA_DIR`, and release revision in `docker/.env`.
`gitskiff.com` is only the project demo domain.

```shell
docker/build.sh
docker/compose.sh prod up -d
```

Production combines shared services with `compose.prod.yml`, publishes only
gateway ports, and includes no Mailpit or database containers. Optional
PostgreSQL/Redis/MinIO require `compose.infra.yml` explicitly. See
[deployment.md](docs/deployment.md) for TLS, configuration, and upgrades.

### Seeded accounts

On a new database the first `bin/rails db:migrate` ends with `seeder:install`:
the preset seeds (`db/seeds/`), which create the super-admin account, and then
the demo data (`seeder:demo`: the demo team with six members, a sprint,
tickets and knowledge-base documents). The demo content explains the features
it uses and is ordinary data, small enough to edit or delete; an existing
database only gets it by hand, with `bin/rails seeder:demo`.

| Username | Email | Initial password |
|----------|-------|------------------|
| `demo-admin` | `admin@gitskiff.com` | `gitskiff123` |

The demo members (`demo-alice`, `demo-bob`, `demo-eve`, `demo-carol`,
`demo-dave`, `demo-jenkins`) use the same initial password.

> **Change the password at the first sign-in.** The initial password is public,
> so every seeded account is forced to choose its own password before it can
> use the site. Sign in as `demo-admin` and change it before the instance is
> reachable by anyone else. `ADMIN_USERNAME` / `ADMIN_EMAIL` override the admin
> username and email.

### Git client requirements

Git LFS needs **git-lfs 3.0 or newer** on the client. Over SSH remotes
GitSkiff only speaks the pure-SSH transfer protocol (`git-lfs-transfer`)
introduced in git-lfs 3.0; the older `git-lfs-authenticate` flow is not
supported. HTTPS remotes authenticate with username + password or a personal
access token.

---

## Product Scope

GitSkiff targets engineering organizations that want code, tickets, sprints
and documentation in one self-hosted system with one set of accounts and
permissions, instead of integrating a Git host, an issue tracker and a wiki —
and that want AI agents to work across all of it without the data leaving
their servers. Many of them arrive when large artifacts or heavy build queues
outgrow a hosted plan's LFS quota and free build minutes. Ticket types,
fields, states and team templates adapt to each team's own workflow.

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

The ticket, sprint, knowledge-base, notification and CI/CD systems, API v2,
OAuth and the MCP server are original work. The repository and pull-request
domain is modelled on GitLab CE's design and implemented independently; its
Git-facing layer (`lib/git_object/`, `lib/gitaly_client/`, `app/git/` and a set
of helpers) is derived from GitLab CE (MIT). Gitaly (`golang/gitaly`) and the
LFS server (`golang/git-lfs`) are forks of MIT-licensed upstream projects; the
Git gateways and hooks are adapted with reference to GitLab Shell and GitLab's
hook flow. The per-component list is in
[docs/attribution.md](docs/attribution.md).

---

## Documentation

The essentials; every other document is indexed in
[docs/README.md](docs/README.md).

| Topic                                       | Document                                                       |
| ------------------------------------------- | -------------------------------------------------------------- |
| Architecture, components and stack          | [docs/architecture.md](docs/architecture.md)                   |
| Local development (environment and ports)   | [docs/development.md](docs/development.md)                     |
| Local development with Docker               | [docs/docker_development.md](docs/docker_development.md)       |
| Production deployment                       | [docs/deployment.md](docs/deployment.md)                       |
| Hardware requirements                       | [docs/hardware.md](docs/hardware.md)                           |
| API v2 design and the OpenAPI spec          | [docs/api_design.md](docs/api_design.md)                       |
| Testing (`bin/test`)                        | [docs/testing.md](docs/testing.md)                             |
| Coding conventions                          | [CLAUDE.md](CLAUDE.md)                                         |
| **More documentation** (full index)         | [docs/README.md](docs/README.md)                               |

---

## License

GitSkiff is **source-available** under the
[PolyForm Shield License 1.0.0](LICENSE). It is free to use, but it is not an
OSI-approved open-source license: you may not use GitSkiff to build a product
or service that competes with it.

| Use | License terms |
| --- | --- |
| Self-host GitSkiff for yourself, your team, or your company | Permitted |
| Use GitSkiff internally to develop commercial products | Permitted |
| Modify and share GitSkiff, including public forks | Permitted for non-competing purposes, subject to the license and notice requirements |
| Provide a competing Git hosting or code collaboration product or service, whether paid or free | Requires separate permission |

For commercial licensing or questions about customer deployments, managed
hosting, or product integrations, contact the author:

- WeChat: `lucky__neo`
- Telegram: [@lucky_neo2468](https://t.me/lucky_neo2468)
- WhatsApp: [+44 7563 898893](https://wa.me/447563898893)

Third-party components (the GitLab CE-derived modules, Gitaly,
git-lfs-server and vendored files) keep their original licenses; see
[NOTICE](NOTICE).
