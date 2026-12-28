# Gitskiff

Git hosting platform, independently developed by its author, providing repository management, Ticket tracking, Pull Requests, team management, and CI/CD. Gitaly and a few Git-layer modules (`lib/git_object/`, `lib/gitaly/client/`, `app/git/`) are derived from GitLab CE — see README "Origins and Attribution".

**Main branch**: main

**Documentation**: [docs/README.md](docs/README.md) indexes every developer document; [docs/architecture.md](docs/architecture.md) is the component overview and [docs/frontend/frontend.md](docs/frontend/frontend.md) the explanatory companion of [docs/coding_rules/frontend.md](docs/coding_rules/frontend.md), which holds the binding frontend rules.

---

## Stack

| Layer | Technology |
|-------|-----------|
| Language | Ruby **4.0.10** (`.ruby-version`; rbenv here — `RBENV_VERSION=4.0.10 rbenv exec bundle exec …`) |
| Go (golang/*) | Go **1.26** — every module pins `go 1.26.11` (auth, common, git-gate, git-hook, git-lfs, gitaly, mcp); docker builds use `gitskiff/go-base` (`docker/Dockerfile.go-base`: debian:trixie-slim + Go tarball, `GO_VERSION`) |
| Framework | Rails **8.1.4.1** |
| Database | PostgreSQL 18 |
| Cache / Queue | Redis + Sidekiq + sidekiq-cron |
| Git backend | Gitaly (gRPC; generated Ruby stubs in `lib/gitaly/proto/`, entry point `lib/gitaly/proto.rb`) |
| Auth | Devise + Doorkeeper (OAuth2) + Pundit |
| Serialization | Alba 3.x |
| Frontend | Rails Views + Turbo + Stimulus + Tailwind CSS (Propshaft) |
| Asset JS | Importmap (`config/importmap.rb`) |

**Notable gems**: `aasm` (state machines), `kaminari` (pagination), `batch-loader` (N+1 prevention), `commonmarker` + `sanitize` (Markdown), `aws-sdk-s3`.

---

## Project Layout

```
app/
  controllers/      # Rails controllers
    api/v1/         # Machine API: HMAC-signed internal endpoints and inbound hooks
    api/v2/         # REST API v2 controllers
    users/          # The user's own pages: home, inbox, profile settings, public profile, Devise (views in views/users/<controller>/)
    teams/          # Team pages (views in views/teams/<controller>/)
    repos/          # Repository pages; Repos::BaseController loads the repository (views in views/repos/<controller>/)
    admin/          # Admin-panel controllers
  models/           # ActiveRecord models
  services/         # Service objects, nested by feature (Service::Base in services/service/base.rb)
  jobs/             # Sidekiq jobs
  serializers/      # Alba serializers (API v2, webhooks/v1)
  policies/         # Pundit policies
  helpers/          # View helpers (ui_icons_helper.rb, ui_components_helper.rb …)
  views/            # ERB templates grouped by controller; shared components in views/shared/ (§F1)
  javascript/
    application.js  # Turbo setup, custom confirm dialog
    flash.js        # The shared flash renderer (§F6 "Flash messages")
    controllers/    # Stimulus controllers (controllers/index.js eager-loads them)
    lib/            # Controller-independent helpers (debounce, mention picker, mermaid renderer, time_format …)
  mailers/
  validators/
  channels/         # ActionCable connection
  git/              # Git-layer domain objects (blob, tree, commit, diff, conflict …)
  lib/              # App-dependent code that is none of the above (PageSizes, Manual, FlyoutMenus, markdown/ …)
lib/                # Code independent of the application (gitskiff/, git_object/, gitaly/, core_ext/, tasks/ …)
config/
  routes.rb         # Draws 8 sub-files from config/routes/
  routes/           # api_v2.rb, api_v1.rb, auth.rb, misc.rb, admin.rb, team.rb, user.rb, repo.rb
  settings.yml      # Main app config (gitskiff: key under each environment)
  importmap.rb      # JS package pins (CodeMirror 6, flatpickr, Stimulus, Turbo)
  locales/          # Split per top-level key; config/i18n-tasks.yml routes each key to its file
    app.en.yml / app.zh-CN.yml      # application strings (§G9)
    templates.*.yml                 # the team description templates (README, pull request, ticket, KB document)
    kb_notifications.*.yml          # knowledge-base notification and inbox texts
    manuals.*.yml                   # the user manual (§G10)
db/
  schema.rb         # see Database
  migrate/
  seeds/            # Idempotent, loaded in order by db:seed
    001_admin_user.rb           # the super-admin account
    002_ticket_data.rb          # priorities / states / field sets / fields
    003_team_roles.rb           # the system team roles
    004_system_settings.rb      # one empty row per settings section
    005_ci_bot_user.rb          # the CI bot account
    006_mcp_oauth_applications.rb  # one MCP OAuth application per account
    demo/                       # demo team / tickets / knowledge base — `bin/rails seeder:demo`, not db:seed;
                                #   `seeder:install` (presets + demo, once per database) is hooked onto db:migrate
    test.rb                     # the integration suites' base set (test environment only)
docker/
  compose.yml       # Shared application services
  compose.dev.yml   # Full local container stack, including PG/Redis/MinIO/Mailpit
  compose.prod.yml  # Customer deployment; external infrastructure by default
  compose.infra.yml # Optional production/demo PG/Redis/MinIO
  compose.ci.yml    # Optional Jenkins CI stack (compose.sh dev --ci / ci); docs/operations/jenkins_ci.md
  compose.sh        # Explicit dev/prod entrypoint
  docker-bake.hcl   # Image build graph (group `web` = rails + gateway)
  Dockerfile.rails  # Rails image + gateway image (nginx with the same build's assets)
  Dockerfile.golang # git-gate (http-gate / ssh-gate), lfsd and mcp images; gitaly, jenkins and
                    #   the CI image have their own Dockerfile.<name>
  rails/            # entrypoint.sh, production.rb, puma.rb
  nginx/            # Reverse-proxy + SSH stream config, the static error pages
  postgres/         # init.sh
  git-gate/ gitaly/ lfsd/ mcp/ jenkins/ minio/ secrets/   # per-service config templates and entrypoints
docs/               # Developer docs by subject (README.md is the index): coding_rules/, operations/,
                    #   design/, git/, api/ (api/v2/ = OpenAPI sources), frontend/, testing/
                    #   (testing/features.md = feature → test map, §G11)
integrations/jenkins/   # Shared Library of the CI/CD integration; the root Jenkinsfile is Gitskiff's own checks
golang/             # auth, common, git-gate, git-hook, git-lfs, gitaly, mcp
```

---

## Database

```yaml
# config/database.yml — all values env-driven
development:
  adapter: postgresql
  database: $DB_NAME          # default: gitskiff_dev
  username: $DB_USERNAME
  password: $DB_PASSWORD
  host:     $DB_HOST
  port:     $DB_PORT
  pool:     $DB_POOL          # default: 5
```

Schema version: `2026_12_27_000002` — **80 tables**. `bin/test` re-dumps `db/schema.rb` from the migrated test database; never hand-edit it.

---

## API

`/api/v2/*` is the public open API for users and integrations: PAT / API-audience OAuth tokens only, no internal signature, no MCP-audience tokens (the MCP service exchanges them via `/api/v1/internal/oauth/exchange`). `/api/v1/*` is the machine API, isolated from v2: `/api/v1/internal/*` is HMAC-signed for git-gate / git-hook / Gitaly / MCP, and every machine-to-machine or inbound webhook endpoint (CI reporting, provider callbacks) goes into v1, never v2. v1 never accepts PATs, OAuth tokens or sessions.

**Before adding or changing any API endpoint, read [docs/api/api_design.md](docs/api/api_design.md)** — architecture, implementation rules, OpenAPI authoring rules and integration test rules. Every API v2 change must, in the same change:
- update the OpenAPI spec in `docs/api/v2/`, then run `bin/rails api:docs:check`;
- add or update its integration tests in `test/integration/api/v2/` (run with `bin/test`, which runs `bin/rails test` on the rebuilt `gitskiff_test` with the `Procfile.test` dependency stack).

**Token scope parity — PAT and OAuth application scope options must always be identical, and together they must cover every authenticated API v2 endpoint.** The vocabulary lives in one place: `PersonalAccessToken::RESOURCES × ACCESS_LEVELS`. It is enforced structurally: both token UIs render `shared/_scope_matrix` from that constant; the Doorkeeper scope list (`config/initializers/doorkeeper.rb`) mirrors it verbatim with a model test asserting the match (`OauthAccessTokenTest`); every authenticated v2 endpoint declares its scope via `requires_scope` (directly or via a shared concern — undeclared actions are denied to tokens). Adding an endpoint or resource family updates, in the same change: `RESOURCES`, the Doorkeeper list, the `profiles.access_tokens.*` scope locales, the OpenAPI security scopes, and the `requires_scope` declarations.

---

## Ticket System — Dynamic Table Design

Ticket is the core **dynamic-schema model**: `tickets` holds only universal columns; per-type fields are defined in `ticket_fields` (via `ticket_types`) and stored in `ticket_field_values`. **Read [docs/design/ticket_system.md](docs/design/ticket_system.md) before changing ticket models, fields, queries or seeds** — association chain, table reference, system field matrix, query patterns.

Rules that always apply:
- Association name is `ticket_type` (`belongs_to :ticket_type, foreign_key: :field_set_id`) everywhere.
- Write a field value to the column matching `ticket_fields.value_type` (`value_num` / `value_dt` / `value_bool` / `value_int` / `value_ints` / `value_text`); one row per (ticket, field).
- Lists must preload values: `includes(:ticket_field_values, ticket_type: :ticket_fields)` — no per-ticket field lookups.
- Phases: `not_started` / `progressing` / `resolved` / `rejected` — value = `ticket_phases.*` key = English label, from the `TicketState` enum (`phase_` prefix: `phase_resolved?`, `Ticket.phase_resolved`); `TicketState.phase_*` and `Ticket.phase_*` are scopes — a single value is `TicketState.phases[:resolved]`; use `TicketAttributes::STATE_PHASES` / `UNFINISHED_PHASES` / `FINISHED_PHASES`, never literal values or another set of phase labels. Show a phase as `ticket_phase_tag` (icon + label, `--phase-*` color), never like a state pill. See docs/design/ticket_system.md "Phases".
- A field's storage identity (`field_key`, `value_type`, `name_i18n_key`, `is_system`, `ticket_field_set_id`) never changes; system ticket types are never deleted; `cf_title` / `cf_description` are never deleted.
- A ticket's kind comes from `team_id`, never from `repo_id`: a team ticket (`team_id > 0`) belongs to its team whether or not it is bound to a repository (`repo_id` is only the binding — page, nesting, ident and API stay the team's); only a personal-repository issue (`team_id` 0, the `repo_issue` type, which no team uses) belongs to its repository. Permissions do follow the binding: a ticket bound to a repository — team ticket or personal issue — answers through the repository access level (`RepoConcerns::Issue`), a team ticket without one through the team role's ticket bits; linking or unlinking a team ticket is Repo Maintainer's (`bind_ticket`). Branch on `team_scoped?`, not `in_repo?`. In the UI a team's tickets are **Tickets** (中文 **工作项**) everywhere, a team repository's tab included; only a personal repository has **Issues**. See docs/design/ticket_system.md "Repository binding" and docs/design/repo_permissions.md "Ticket actions".
- Idents are Jira-style `KEY-NUMBER` (`ISSUE-12`): `Ticket#ident` is computed from `ticket_type.ident_key` + `tickets.ident_iid` (allocated on create and on a type change, counted per team + type — team repository issues included, so an ident is unique within its team; per repository + type only for personal-repository issues); there is no ident column — look up one ticket of a team with `Ticket.where_team_ident(team, ident)` / `find_by_team_ident`, batches on an already-scoped relation with `where_idents`, parse with `Ticket.parse_ident`, and preload `ticket_type` wherever idents are listed. The ident regexes live in `Gitskiff::Regex` (`TICKET_IDENT*`). See docs/design/ticket_system.md "Idents".

---

## CI/CD — Trigger Webhooks, Check Runs, and Merge Gates

Read [docs/design/cicd_design.md](docs/design/cicd_design.md) before changing CI/CD integrations, jobs, `check_runs`, the trigger/callback contract, or gate rules. Gitskiff is the hosting side only: it triggers external CI with a signed webhook, receives per-run callbacks, shows results and gates merges; execution lives in the repository's Jenkinsfile. Only four tables exist (`cicd_integrations`, `cicd_integration_repos`, `cicd_integration_events`, `check_runs`); report import, findings, steps, gate overrides and deployment tracking were removed and must not be reintroduced without a new design. The v8 check loop is implemented end to end (S0–S6): team-scoped integrations with send-test and delivery log, repository jobs (checks, events, branch filters, timeout), EventBus-driven triggering (`app/services/event_bus/listeners.rb` → `Cicd::Trigger`, one main run + child check runs, idempotent, superseding), the per-run-token callback endpoint `POST /api/v1/hooks/cicd/runs/:id` (forward-only state machine, timeout sweeps), the PR checks tab with live refresh (custom `cicd_refresh` Turbo stream action), required-check merge gates (`PullRequests::CheckGate` wired into `MergeService`), and the Jenkins side (Shared Library in `integrations/jenkins/shared-library/`, root `Jenkinsfile`, local stack `docker/compose.ci.yml`, seeds via `bin/rails ci:seed`). Not implemented by design — do not "fix" silently: `strict_status_checks` is stored but never read by the gate, commit/branch-list status icons and a failed-required-check notification do not exist. The end-to-end checklist in [docs/operations/jenkins_ci.md](docs/operations/jenkins_ci.md) is the user-run verification of the loop. Never run migrations automatically.

---

## Event Bus — Notifications

All notifications (inbox, email, webhooks, IM) go through `EventBus.publish(key, actor:, subject:, ...)`; never call mailers, hooks or IM clients directly. **Read [docs/design/event_bus_design.md](docs/design/event_bus_design.md) before adding events or touching `app/services/event_bus/`, `app/services/dispatcher/` or the `notify_*` tables** — pipeline, tables, registry DSL, event catalog, channels, TODO list.

Rules that always apply:
- Every event key is declared in `EventBus::Registry` and has a publish call; add `event_bus.events.<key>` to both locales.
- Message content comes from the Presenter (`app/services/event_bus/presenters/`) — change it there, not in mail / inbox views.
- Recipient reasons are internal to Fanout; never persist or display them.
- Webhook bodies are the public v1 contract: change them only in `app/serializers/webhooks/v1/`, together with [docs/api/webhooks.md](docs/api/webhooks.md) and its payload test; never send account emails.

---

## Coding Conventions

**Before writing or changing code, read [docs/coding_rules/general.md](docs/coding_rules/general.md)** (rules `§G1`…); **for anything a user sees, also [docs/coding_rules/frontend.md](docs/coding_rules/frontend.md) (rules `§F1`…).** Their rules bind like the ones in this file. The ones that must never be broken:

- Never run migrations; generate the file only (§G4). Never change a local account's password or credentials.
- Code comments are English only (§G2).
- No hardcoded user-facing strings: `t('key')`, both `en` and `zh-CN` (§G9). A team's ticket is "ticket" / 工作项, with no synonym.
- Follow Rails defaults (`load_defaults 8.1`, Zeitwerk naming, REST routes); tests mirror the source path and are listed in `test/integration_plan.rb` and `docs/testing/features.md` (§G11).
- Pagination sizes come from `PageSizes` (§G5); server time is UTC, never `Time.now` / `Date.today` (§G6).
- Reuse shared view components; colors and sizes come from tokens and shared classes; no native `alert` / `confirm`; no CDN.

---

## Key Config Files

| File | Purpose |
|------|---------|
| `config/settings.yml` | Main app config under `gitskiff:` key; sensitive values from ENV |
| `system_settings` table | Runtime settings edited at `/admin/system_settings`, applied without restart (mail / SMTP, sign-up, site name, retention, limits). One row per section, seeded with `value = {}` by `db/seeds/004_system_settings.rb` (empty value / missing key = settings.yml / .env default): `key` + `value` jsonb (switch under `enabled`, config keys validated against `SystemSetting::Registry` (`app/models/system_setting/registry.rb`), which declares typed fields with settings.yml defaults). Keys ending in `_secret` are stored encrypted and only re-encrypted when changed; never add columns for a new setting; read via `SystemSetting.enabled?(:key)` / `SystemSetting.get(:key, :field)`, never `Settings.*` for those values. Boot-time config (host, secrets, infrastructure) stays in settings.yml / ENV |
| `.env.example.dev` | Native local-dev ENV template — copy to the root `.env` (never read in production). Production uses `docker/.env.example.prod` → `docker/.env` + `docker/config.yml` |
| `config/sidekiq.yml` | Sidekiq queues and weights (`post_receive` 10, `notification` 8, `common` 3, `default` 1 …) — every queue a job's `queue_as` names, and only those: a queue no job names is not listed, and a job whose `queue_as` names a queue missing here never runs |
| `config/sidekiq_cron.yml` | The recurring jobs (every entry an ActiveJob with `active_job: true`); loaded on Sidekiq startup by `config/initializers/sidekiq.rb`, which also takes the Redis URL from `REDIS_URL` |

---

## Local Development

There are two independent local workflows: `bin/dev` ([docs/operations/development.md](docs/operations/development.md)) and the complete Docker stack (`docker/build-dev.sh`, `docker/compose.sh dev up -d`; [docs/operations/docker_development.md](docs/operations/docker_development.md)). `bin/dev` runs Rails, Sidekiq and the Tailwind watch natively and the Go services — Gitaly, the git gates, lfsd, MCP — in their production images (`gitskiff/<service>:dev`, built by hand with `bin/dev-go build`, the same Linux binaries and entrypoints as a deployment; macOS builds differ in GNU vs BSD tools and are no longer what `bin/dev` runs). The Docker stack starts every service in containers. Only `bin/test` still runs natively built Go binaries (`golang/build-all.sh`). Customer deployments use `docker/compose.sh prod` with external infrastructure by default. Never start either stack to validate changes automatically: existing container entrypoints run migrations. Use `config` validation or the standalone Compose configuration tests instead.

The local default URL is `http://gitskiff.test` (hosts entry, no certificate required); HTTPS with mkcert is optional for Claude MCP testing. `gitskiff.com` is the project demo domain. Customer deployments configure their own canonical domain; see [docs/operations/deployment.md](docs/operations/deployment.md#customer-domains-and-the-demo-environment). Read [docs/operations/development.md](docs/operations/development.md) for matching Rails/ActionCable, optional nginx TLS, Git/LFS, and MCP configuration. Do not hardcode the demo domain for customer deployments or replace deployed URLs/product email identities when editing local host settings.

```bash
bundle install
bin/rails db:create db:schema:load   # db:migrate runs seeder:install on a fresh database (§G4)
bin/rails db:seed                    # every file in db/seeds/, in order (ticket presets included)
bin/rails seeder:install             # demo team / tickets / knowledge base, once per database (seeder:demo to add them later by hand)
bin/dev-go build                     # the Go :dev images bin/dev runs (gitaly, git-gate, lfsd, mcp); again after Go changes
bin/dev                              # foreman (Procfile.dev): Rails, Sidekiq, the Tailwind watch native; Gitaly,
                                     #   http-gate / ssh-gate, lfsd, MCP, MinIO, Mailpit, nginx in containers (Jenkins with bin/dev --ci)
```

Without `bin/dev`, the minimum is `bundle exec rails s` plus `bundle exec sidekiq` in a second terminal. Queue weights are in `config/sidekiq.yml`; the recurring jobs in `config/sidekiq_cron.yml`.

Local dev login for manual UI testing: the seeded accounts in [docs/operations/development.md](docs/operations/development.md), or a personal account recorded in the git-ignored `CLAUDE.local.md`.
**Never change any local account's password or credentials** (e.g. via `update_columns(encrypted_password: ...)` or similar) — always reuse the existing credentials.

---

## Architecture Notes

- **PR reviews**: verdicts are computed from append-only `pr_reviews` rows, never stored; `pr_reviewers` is only the assignment. Never add a stored result or rewrite a review — read [docs/design/pull_request_reviews.md](docs/design/pull_request_reviews.md) before changing reviews, the review gate or the `outdate_pr_rereview` toggle.
- **Path history**: an old namespace or repository address is an alias of the same id, never a second row — one `namespace_path_histories` row per namespace rename (`NsPathHistory`), one `repo_path_histories` row per repository path rename (`RepoPathHistory`), written inside the saving transaction (`after_update`, `saved_change_to_*?`); a transfer records nothing and drops the repository's aliases, a destroy deletes the rows. `Repo.find_with_namespace` resolves the namespace first (current path, else alias), then the repository by `namespace_id` (current path, else alias); the Rails route constraints still match current paths only, so old addresses resolve for git, not for pages. An address still owned by someone is refused before the save (`Namespace.path_taken?`, `Repo.exists_same_path_with_namespace?` / `can_update_path_with_namespace?`, the `path_free_of_aliases` validation), never taken over — no `disabled` flags, no cascades, no cache, no job. Read [docs/design/path_history.md](docs/design/path_history.md) before changing renames, transfers, `NsPathHistory` / `RepoPathHistory`, `Namespace.find_by_path` / `User.find_by_username` or `Repo.find_with_namespace`.
- **Error pages**: 4xx are rendered by Rails (`render_403` / `render_404`, or `ErrorsController` as `config.exceptions_app` for escaped exceptions, any method, HTML or JSON). 5xx are never rendered by Rails in production: it answers with the bare status and the gateway serves the static pages in `docker/nginx/errors/` (`nginx/prod/error_pages.conf`; `/api/` is never intercepted). Development shows the Rails debug page. Details: [docker/frontend-assets.md](docker/frontend-assets.md#6-error-pages)
- **Own CI**: the root `Jenkinsfile` is Gitskiff's own checks for the optional Jenkins stack (`docker/compose.ci.yml`, `docker/Dockerfile.ci`; [docs/operations/jenkins_ci.md](docs/operations/jenkins_ci.md)). The CI/CD job `ci` that `bin/rails ci:seed` creates triggers it; each stage is one check, reports through the Shared Library into the PR checks tab and the merge gate. Started by hand it runs every check and reports nothing. There is no other CI config (no GitHub Actions / GitLab CI), and the file is owned by CODEOWNERS.
- **No `description_json`** on tickets — Markdown editor only, no JSON rich-text structure
