# Documentation Index

Complete index of GitSkiff documentation. The root
[README](../README.md) keeps only the setup and deployment essentials;
everything else is listed here.

Coding conventions live in [coding_rules_general.md](coding_rules_general.md), the frontend ones in
[coding_rules_frontend.md](coding_rules_frontend.md); [CLAUDE.md](../CLAUDE.md) points to both.

## Setup and operations

- [Local Development](development.md) — the native `bin/dev` stack:
  ports, root `.env`, toolchains, HTTPS and MCP options, seeded accounts.
- [Local development with Docker](docker_development.md) — the complete
  container stack as an alternative to `bin/dev`: data, ports, local
  credentials, rebuilds, HTTPS/MCP considerations.
- [Production Deployment](deployment.md) — customer domains, TLS,
  configuration, upgrades, `compose.prod.yml` / `compose.infra.yml`.
- [System administration](system_administration.md) — the `/admin` dashboard,
  access requirements, and available panels.
- [Hardware Requirements](hardware.md) — minimum and recommended sizing,
  measured memory footprint.
- [Frontend assets in the Docker runtime](../docker/frontend-assets.md) —
  how CSS, fonts and JavaScript are compiled once into the `rails` and
  `gateway` images, and the static error pages nginx serves.

## Architecture and product

- [Architecture](architecture.md) — components, service boundaries,
  authentication between components, the full stack.
- [Features and test coverage](features.md) — every feature mapped to the
  tests that cover it, kept in step by `features:check`.
- [Frontend](frontend.md) — Hotwire, layouts, editor, assets, icons; the
  vendored packages and their upgrade procedure are in
  [vendor/javascript/README.md](../vendor/javascript/README.md).
- [Origins and Attribution](attribution.md) — per-component upstream
  derivation and licenses.

## Subsystem designs

- [Ticket System](ticket_system.md) — dynamic-schema tickets: per-type
  fields, typed value storage, immutable field identity, query rules.
- [Sprints](sprints.md) — the status lifecycle (start / complete / reopen),
  completion rollover, planning page and ticket moves.
- [Knowledge base storage](knowledge_base_storage.md) — PostgreSQL-backed
  team documents: navigation, concurrency, the recycle bin, full-text search.
- [CI/CD](cicd_design.md) — the webhook-based check loop (v8): triggers,
  per-run callbacks, PR checks, required-check merge gates.
- [Jenkins CI](jenkins_ci.md) — the optional local Jenkins stack and the
  end-to-end verification checklist; the Jenkins-side library is documented
  in [integrations/jenkins/shared-library/README.md](../integrations/jenkins/shared-library/README.md).
- [Pull request revert](pull_request_revert.md) — what a merge records, how
  unfinished merges are completed, and how the revert pull request is built.
- [Pull request reviews](pull_request_reviews.md) — verdicts computed from
  append-only review rows, the review gate (required approvals, code owners),
  writing and dismissing reviews.
- [Event Bus](event_bus_design.md) — one pipeline for every notification:
  registry, fan-out, presenters, channels.
- [Webhooks](webhooks.md) — the public payload v1 receiver contract.
- [MCP Server](mcp_server.md) — technology selection, OAuth 2.1 resource
  server, tool surface.
- [Repo Permissions](repo_permissions.md) — the six-tier access scale,
  team roles, visibility, branch protection.
- [Push Validation](push_validation.md) — the Rails `/allowed` flow behind
  every push.
- [Bulk Push Rules](bulk_push_rules.md) — product rules for bulk pushes.
- [Git Hooks](git_hooks.md) — hook business rules and processing lifecycle.
- [Git Hook Hardening](git_hook_hardening.md) — hook failure handling and
  regression tests.
- [Push Event Delivery](post_receive.md) — post-receive processing through
  Rails.
- [Repository migration](repo_migration.md) — `script/migrate-repos`, moving
  repositories from another host from the user's machine.
- [Path History](path_history.md) — how old namespace and repository
  addresses keep resolving: one row per rename, the namespace first.
- [Profile collaboration activity](contributions.md) — the profile
  contribution activity design.
- [Mermaid rendering](mermaid_rendering.md) — the shared server pipeline,
  SVG sanitization and vendored runtime.
- [Search boxes](search_box.md) — the one `search-box` controller: the two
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

- [Gitaly and the git CLI](gitaly_git_cli.md) — why Gitaly shells out to
  the git CLI instead of linking libgit2.
- [Reserved Gitaly RPCs](gitaly_reserved_rpcs.md) — the RPCs no feature reaches
  yet and that are kept on purpose.
- [Repository storage availability](repository_ha.md) — why Gitskiff protects
  one Gitaly node with RAID and backups instead of replicating repositories,
  and how GitLab, GitHub, Gerrit, Gitea and Bitbucket compare.
- [Upstream synchronization](../golang/gitaly/doc/upstream_sync.md) — the
  ledger of ported upstream Gitaly changes and their verification (lives in
  the fork's own `doc/` directory).

## APIs and testing

- [API design](api_design.md) — architecture and rules for the public
  REST API v2 and the HMAC-signed internal machine API.
- [OpenAPI specification](api_v2/openapi.yaml) — the hand-written spec for
  API v2: the root document plus `api_v2/paths/` (one file per tag) and
  `api_v2/components/`, checked against the routes by `api:docs:check`.
- [Testing](testing.md) — how `bin/test` runs the stack, and the API v2,
  MCP OAuth and notification mail integration suites.
- [Integration test plan](integration_test_plan.md) — one convention for
  integration cases and data.
