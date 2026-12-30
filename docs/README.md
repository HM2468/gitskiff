# Documentation Index

Complete index of GitSkiff documentation. The root
[README](../README.md) keeps only the setup and deployment essentials;
everything else is listed here.

Coding conventions live in [coding_rules/general.md](coding_rules/general.md), the frontend ones in
[coding_rules/frontend.md](coding_rules/frontend.md), lint and generated files in
[coding_rules/lint.md](coding_rules/lint.md); [CLAUDE.md](../CLAUDE.md) points to them.

The documents are grouped by subject; [architecture.md](architecture.md)
and [attribution.md](attribution.md) sit beside this index.

| Directory | Holds |
|---|---|
| `coding_rules/` | the binding rules: general, lint, frontend, shared components, themes |
| `operations/` | local development, deployment, running an instance |
| `design/` | subsystem designs: tickets, pull requests, CI/CD, notifications, permissions … |
| `git/` | the Git layer: hooks, push processing, Gitaly |
| `api/` | API design, webhooks, the MCP server, the OpenAPI sources (`api/v2/`) |
| `frontend/` | how the frontend is put together |
| `testing/` | test documents and the feature map |

## Start here

- [Project layout](project_layout.md) — stack, directory map, database.
- [Configuration files](operations/configuration.md) — what is configured where.

## Setup and operations

- [Local Development](operations/development.md) — the native `bin/dev` stack:
  ports, root `.env`, toolchains, HTTPS and MCP options, seeded accounts.
- [Local development with Docker](operations/docker_development.md) — the complete
  container stack as an alternative to `bin/dev`: data, ports, local
  credentials, rebuilds, HTTPS/MCP considerations.
- [Production Deployment](operations/deployment.md) — customer domains, TLS,
  configuration, upgrades, `compose.prod.yml` / `compose.infra.yml`.
- [System administration](operations/system_administration.md) — the `/admin` dashboard,
  access requirements, and available panels.
- [Hardware Requirements](operations/hardware.md) — minimum and recommended sizing,
  measured memory footprint.
- [Frontend assets in the Docker runtime](../docker/frontend-assets.md) —
  how CSS, fonts and JavaScript are compiled once into the `rails` and
  `gateway` images, and the static error pages nginx serves.

## Architecture and product

- [Architecture](architecture.md) — components, service boundaries,
  authentication between components, the full stack.
- [Features and test coverage](testing/features.md) — every feature mapped to the
  tests that cover it, kept in step by `features:check`.
- [Frontend](frontend/frontend.md) — Hotwire, layouts, editor, assets, icons; the
  vendored packages and their upgrade procedure are in
  [vendor/javascript/README.md](../vendor/javascript/README.md).
- [Origins and Attribution](attribution.md) — per-component upstream
  derivation and licenses.

## Subsystem designs

- [Ticket System](design/ticket_system.md) — dynamic-schema tickets: per-type
  fields, typed value storage, immutable field identity, query rules.
- [Sprints](design/sprints.md) — the status lifecycle (start / complete / reopen),
  completion rollover, planning page and ticket moves.
- [Knowledge base storage](design/knowledge_base_storage.md) — PostgreSQL-backed
  team documents: navigation, concurrency, the recycle bin, full-text search.
- [CI/CD](design/cicd_design.md) — the webhook-based check loop (v8): triggers,
  per-run callbacks, PR checks, required-check merge gates.
- [Jenkins CI](operations/jenkins_ci.md) — the optional local Jenkins stack, its
  images and the end-to-end verification checklist.
- [Connecting Jenkins](../integrations/jenkins/README.md) — the Shared Library and
  the setup on both sides for a Jenkins of your own.
- [Integrations](../integrations/README.md) — what the `integrations/` directory
  holds: code third-party systems load to talk to Gitskiff.
- [Pull request revert](design/pull_request_revert.md) — what a merge records, how
  unfinished merges are completed, and how the revert pull request is built.
- [Pull request reviews](design/pull_request_reviews.md) — verdicts computed from
  append-only review rows, the review gate (required approvals, code owners),
  writing and dismissing reviews.
- [Event Bus](design/event_bus_design.md) — one pipeline for every notification:
  registry, fan-out, presenters, channels.
- [Webhooks](api/webhooks.md) — the public payload v1 receiver contract.
- [MCP Server](api/mcp_server.md) — technology selection, OAuth 2.1 resource
  server, tool surface.
- [Repo Permissions](design/repo_permissions.md) — the six-tier access scale,
  team roles, visibility, branch protection.
- [Push Validation](git/push_validation.md) — the Rails `/allowed` flow behind
  every push.
- [Bulk Push Rules](git/bulk_push_rules.md) — product rules for bulk pushes.
- [Git Hooks](git/git_hooks.md) — hook business rules and processing lifecycle.
- [Git Hook Hardening](git/git_hook_hardening.md) — hook failure handling and
  regression tests.
- [Push Event Delivery](git/post_receive.md) — post-receive processing through
  Rails.
- [Repository migration](operations/repo_migration.md) — `script/migrate-repos`, moving
  repositories from another host from the user's machine.
- [Path History](design/path_history.md) — how old namespace and repository
  addresses keep resolving: one row per rename, the namespace first.
- [Profile collaboration activity](design/contributions.md) — the profile
  contribution activity design.
- [Mermaid rendering](frontend/mermaid_rendering.md) — the shared server pipeline,
  SVG sanitization and vendored runtime.
- [Search boxes](frontend/search_box.md) — the one `search-box` controller: the two
  pause values, why they are what they are, how to retune them.

## Go services

Each service module under `golang/` has its own README (build, configuration,
endpoints); the two shared libraries — `auth` (`gitskiff.dev/internalauth`,
the HMAC signing and verification of the internal API every service uses,
with its Redis nonce store) and `common` (`common/redis`, the Redis client
behind that nonce store, lfsd and mcp) — are documented by their package
comments. The design decisions live in the documents above.

- [git-gate](../golang/git-gate/README.md) — `http-gate` and `ssh-gate`, the
  Git HTTP and SSH gateways that authorize against Rails and forward to
  Gitaly and lfsd.
- [git-hook (pushguard)](../golang/git-hook/README.md) — the server-side
  `pre-receive` / `update` / `post-receive` hooks Gitaly runs on a push.
- [lfsd](../golang/git-lfs/README.md) — the Git LFS server behind the gates.
- [gitskiff-mcp](../golang/mcp/README.md) — the MCP server agents connect to.
- [Gitaly fork notes](../golang/gitaly/README.md) — what GitSkiff changes on
  top of upstream Gitaly; the design documents below explain why.

## Git layer (Gitaly)

- [Gitaly and the git CLI](git/gitaly_git_cli.md) — why Gitaly shells out to
  the git CLI instead of linking libgit2.
- [Reserved Gitaly RPCs](git/gitaly_reserved_rpcs.md) — the RPCs no feature reaches
  yet and that are kept on purpose.
- [Repository storage availability](git/repository_ha.md) — why Gitskiff protects
  one Gitaly node with RAID and backups instead of replicating repositories,
  and how GitLab, GitHub, Gerrit, Gitea and Bitbucket compare.
- [Upstream synchronization](../golang/gitaly/doc/upstream_sync.md) — the
  ledger of ported upstream Gitaly changes and their verification (lives in
  the fork's own `doc/` directory).

## APIs and testing

- [API design](api/api_design.md) — architecture and rules for the public
  REST API v2 and the HMAC-signed internal machine API.
- [OpenAPI specification](api/v2/openapi.yaml) — the hand-written spec for
  API v2: the root document plus `api/v2/paths/` (one file per tag) and
  `api/v2/components/`, checked against the routes by `api:docs:check`.
- [Testing](testing/testing.md) — how `bin/test` runs the stack, and the API v2,
  MCP OAuth and notification mail integration suites.
- [Integration test plan](testing/integration_test_plan.md) — one convention for
  integration cases and data.
