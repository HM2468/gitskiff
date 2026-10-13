# GitSkiff

GitSkiff is a self-hosted Git collaboration platform built with Ruby on Rails
and Go. It is being modernized from an early open-source GitLab codebase and
uses GitLab's Gitaly as its repository backend.

The project focuses on repository management, code review and adaptable team
workflows without attempting to reproduce every feature of a full GitLab
installation. It is also an independent engineering project exploring the
modernization of a large legacy Rails application and its integration with Go
services and production-grade Git infrastructure.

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

```text
Git clients
   |-- SSH --------------------> git-gate (ssh-gate) --+
   |-- Smart HTTP ------------> git-gate (http-gate) -+--> Gitaly --> repositories
   `-- Git LFS HTTP -----------> LFS service ---------+--> object storage
                                  |
Web/API clients --> Rails application <--> PostgreSQL / Redis / Sidekiq
                         |
                         `--> authorization, policies and collaboration workflows

Git receive-pack --> server-side hooks --> push validation and event delivery
```

The Rails application owns users, teams, authorization and collaboration
workflows. `git-gate` authenticates Git protocol requests and streams repository
operations to Gitaly over gRPC. Server-side hooks enforce GitSkiff push policies
and publish post-receive events for asynchronous processing.

---

## Origins and Attribution

GitSkiff combines original work, substantial adaptations and reused upstream
components. The provenance of these parts is documented explicitly:

| Component | Origin | GitSkiff work |
|---|---|---|
| Rails application | Modernized from an early open-source GitLab codebase | Ruby 4/Rails 8 migration, removal of the legacy Grape APIs, new Rails API v2, Turbo/Stimulus UI rewrite, and continued product development |
| `golang/gitaly` | Forked from [GitLab Gitaly](https://gitlab.com/gitlab-org/gitaly) 15.x (MIT, © GitLab B.V.) | GitSkiff module/install integration, configuration and targeted operational customizations |
| `golang/git-lfs` | Forked from [git-lfs-server](https://github.com/unknwon/git-lfs-server) by Joe Chen, commit `a05d57b` (MIT, © 2026 Joe Chen) | GitSkiff forge authorization via the Rails internal API, SSH `git-lfs-authenticate` shared tokens, admin object-list API, storage/config rework |
| `golang/git-gate` | Adapted with reference to [GitLab Shell](https://gitlab.com/gitlab-org/gitlab-shell) and GitLab's Git access flow | Separate SSH and Smart HTTP gateways, GitSkiff authorization integration, Gitaly streaming, LFS authentication and deployment simplification |
| `golang/git-hook` | Inspired by GitLab/Gitaly's server-side hook architecture | GitSkiff-specific push authorization, protected/read-only policies, commit and path validation, large-object checks and Sidekiq event delivery |

GitLab does provide its own server-side hook implementation. In modern GitLab,
Gitaly's `gitaly-hooks` binary is the Git hook entry point for `pre-receive`,
`update`, `post-receive` and `reference-transaction`; it forwards hook execution
to Gitaly's HookService and GitLab's internal authorization flow. GitSkiff's
`golang/git-hook` is a separate implementation for GitSkiff-specific policies
and events—it is not presented as the upstream GitLab hook implementation.

Each upstream component remains subject to its respective license and copyright
notices, kept in the component's `LICENSE` file (`golang/gitaly/LICENSE`,
`golang/git-lfs/LICENSE`). See the component READMEs and repository history for
the upstream versions and GitSkiff changes.

---

## Stack

| Item | Specification |
|---|---|
| Language | Ruby **4.0.2** (RVM) |
| Framework | Rails **8.1.3** |
| Database | PostgreSQL 14 |
| Cache / Queue | Redis + Sidekiq |
| Git backend | GitLab Gitaly (reused in `golang/gitaly`) |
| Git access gateway | Go (`golang/git-gate`), adapted with reference to GitLab Shell |
| Git LFS server | Go (`golang/git-lfs`, `lfsd`), forked from Joe Chen's git-lfs-server |
| Server-side hooks | Go (`golang/git-hook`), inspired by GitLab/Gitaly's hook flow |
| Auth | Devise + Doorkeeper (OAuth2) |
| API serialization | Alba 3.x (v2 API) |
| Frontend | Rails Views + Turbo + Stimulus (rewrite in progress) |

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

| Topic | Document |
|---|---|
| Local development | [docs/development.md](docs/development.md) |
| API design (v2 public, internal) | [docs/api_design.md](docs/api_design.md) |
| Event bus (notifications: inbox, email, webhooks, IM) | [docs/event_bus_design.md](docs/event_bus_design.md) |
| Webhook payload v1 (receiver contract) | [docs/webhooks.md](docs/webhooks.md) |
| Testing (unit, API v2 e2e, mail e2e) | [docs/testing.md](docs/testing.md) |
| Ticket system (dynamic fields) | [docs/ticket-system.md](docs/ticket-system.md) |
| Repo permissions | [docs/repo-permissions.md](docs/repo-permissions.md) |
| Docker deployment | [docker/readme.md](docker/readme.md) |
| Coding conventions | [CLAUDE.md](CLAUDE.md) |
