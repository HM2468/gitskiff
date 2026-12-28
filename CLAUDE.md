# Gitskiff

Git hosting platform, independently developed by its author, providing repository management, Ticket tracking, Pull Requests, team management, and CI/CD. Gitaly and a few Git-layer modules (`lib/git_object/`, `lib/gitaly/client/`, `app/git/`) are derived from GitLab CE — see README "Origins and Attribution".

**Main branch**: main

**Documentation**: [docs/README.md](docs/README.md) indexes every developer document; [docs/architecture.md](docs/architecture.md) is the component overview and [docs/frontend.md](docs/frontend.md) the explanatory companion of [docs/frontend_rules.md](docs/frontend_rules.md), which holds the binding frontend rules.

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
  views/            # ERB templates grouped by controller; shared components in views/shared/ (§7)
  javascript/
    application.js  # Turbo setup, custom confirm dialog
    flash.js        # The shared flash renderer (§6 "Flash messages")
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
    app.en.yml / app.zh-CN.yml      # application strings (§2)
    templates.*.yml                 # the team description templates (README, pull request, ticket, KB document)
    kb_notifications.*.yml          # knowledge-base notification and inbox texts
    manuals.*.yml                   # the user manual (§18)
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
  compose.ci.yml    # Optional Jenkins CI stack (compose.sh dev --ci / ci); docs/jenkins_ci.md
  compose.sh        # Explicit dev/prod entrypoint
  docker-bake.hcl   # Image build graph (group `web` = rails + gateway)
  Dockerfile.rails  # Rails image + gateway image (nginx with the same build's assets)
  Dockerfile.golang # git-gate (http-gate / ssh-gate), lfsd and mcp images; gitaly, jenkins and
                    #   the CI image have their own Dockerfile.<name>
  rails/            # entrypoint.sh, production.rb, puma.rb
  nginx/            # Reverse-proxy + SSH stream config, the static error pages
  postgres/         # init.sh
  git-gate/ gitaly/ lfsd/ mcp/ jenkins/ minio/ secrets/   # per-service config templates and entrypoints
docs/               # Developer docs; README.md is the index, features.md the feature → test map (§22)
integrations/jenkins/   # Shared Library of the CI/CD integration; the root Jenkinsfile is Gitskiff's own checks
golang/             # auth, common, git-gate, git-hook, git-lfs, gitaly, mcp
```

---

## Rails Conventions

Convention over configuration: a URL, a constant name or a source file must be enough to find the related files without searching. These rules bind **new code**; code that predates them is migrated in separate, move-only changes.

- **Routes**: `resources` / `resource`. An action that is not CRUD becomes a sub-resource controller (merging a pull request is `pull_requests/merges#create`, not a `merge` action). Glob routes over `ref + path`, the machine API and webhook callbacks are the exceptions.
- **Controllers**: the user's own pages (`config/routes/user.rb`, the public profile and Devise) live in `app/controllers/users/`, team pages in `app/controllers/teams/`, repository pages in `app/controllers/repos/`, with views in the matching directory — no new `team_*` / `repo_*` controller names.
- **Services**: `app/services/<plural resource>/`, class `XxxService` with one public `call`. A feature keeps one module name across `services/`, `jobs/`, `serializers/` and `policies/`.
- **`app/` or `lib/`**: code that depends on the application (models, settings, jobs) goes in `app/`; `lib/` holds code that does not.
- **Tests** mirror the source path: `app/x/y.rb` → `test/x/y_test.rb`, `lib/y.rb` → `test/lib/y_test.rb`; request flows are under `test/integration/`. Every test file is listed in `test/integration_plan.rb`. Suites built on stub classes instead of the application (the CI/CD ones using `test/test_helpers/`) go in the plan's `standalone` stage, which runs without Rails.
- **Associations**: a `belongs_to` is required by default; declare `optional: true` when the foreign key may be nil or `0` ("none": a personal repository's `team_id`, an unbound ticket's `repo_id`), and on log records that outlive what they point at. Presence is checked when the key is nil or changes. A `has_many` / `has_one` with a custom foreign key, class or scope names its `inverse_of`, or a child built under an unsaved parent fails that check.
- **Framework defaults**: `config.load_defaults 8.1` is on; do not set a default back. CSRF tokens are bound to a form's action and method, so a form that is submitted elsewhere (`formaction`, or an `action` rewritten in JavaScript) passes `authenticity_token: form_authenticity_token`. Tests run without forgery protection, so such a form needs a case that switches it on.
- **No new configuration for loading**: no custom inflection, autoload path, `$LOAD_PATH` entry or core-class patch. File names follow Zeitwerk's defaults.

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

**Before adding or changing any API endpoint, read [docs/api_design.md](docs/api_design.md)** — architecture, implementation rules, OpenAPI authoring rules and integration test rules. Every API v2 change must, in the same change:
- update the OpenAPI spec in `docs/api_v2/`, then run `bin/rails api:docs:check`;
- add or update its integration tests in `test/integration/api/v2/` (run with `bin/test`, which runs `bin/rails test` on the rebuilt `gitskiff_test` with the `Procfile.test` dependency stack).

**Token scope parity — PAT and OAuth application scope options must always be identical, and together they must cover every authenticated API v2 endpoint.** The vocabulary lives in one place: `PersonalAccessToken::RESOURCES × ACCESS_LEVELS`. It is enforced structurally: both token UIs render `shared/_scope_matrix` from that constant; the Doorkeeper scope list (`config/initializers/doorkeeper.rb`) mirrors it verbatim with a model test asserting the match (`OauthAccessTokenTest`); every authenticated v2 endpoint declares its scope via `requires_scope` (directly or via a shared concern — undeclared actions are denied to tokens). Adding an endpoint or resource family updates, in the same change: `RESOURCES`, the Doorkeeper list, the `profiles.access_tokens.*` scope locales, the OpenAPI security scopes, and the `requires_scope` declarations.

---

## Ticket System — Dynamic Table Design

Ticket is the core **dynamic-schema model**: `tickets` holds only universal columns; per-type fields are defined in `ticket_fields` (via `ticket_types`) and stored in `ticket_field_values`. **Read [docs/ticket_system.md](docs/ticket_system.md) before changing ticket models, fields, queries or seeds** — association chain, table reference, system field matrix, query patterns.

Rules that always apply:
- Association name is `ticket_type` (`belongs_to :ticket_type, foreign_key: :field_set_id`) everywhere.
- Write a field value to the column matching `ticket_fields.value_type` (`value_num` / `value_dt` / `value_bool` / `value_int` / `value_ints` / `value_text`); one row per (ticket, field).
- Lists must preload values: `includes(:ticket_field_values, ticket_type: :ticket_fields)` — no per-ticket field lookups.
- Phases: `not_started` / `progressing` / `resolved` / `rejected` — value = `ticket_phases.*` key = English label, from the `TicketState` enum (`phase_` prefix: `phase_resolved?`, `Ticket.phase_resolved`); `TicketState.phase_*` and `Ticket.phase_*` are scopes — a single value is `TicketState.phases[:resolved]`; use `TicketAttributes::STATE_PHASES` / `UNFINISHED_PHASES` / `FINISHED_PHASES`, never literal values or another set of phase labels. Show a phase as `ticket_phase_tag` (icon + label, `--phase-*` color), never like a state pill. See docs/ticket_system.md "Phases".
- A field's storage identity (`field_key`, `value_type`, `name_i18n_key`, `is_system`, `ticket_field_set_id`) never changes; system ticket types are never deleted; `cf_title` / `cf_description` are never deleted.
- A ticket's kind comes from `team_id`, never from `repo_id`: a team ticket (`team_id > 0`) belongs to its team whether or not it is bound to a repository (`repo_id` is only the binding — page, nesting, ident and API stay the team's); only a personal-repository issue (`team_id` 0, the `repo_issue` type, which no team uses) belongs to its repository. Permissions do follow the binding: a ticket bound to a repository — team ticket or personal issue — answers through the repository access level (`RepoConcerns::Issue`), a team ticket without one through the team role's ticket bits; linking or unlinking a team ticket is Repo Maintainer's (`bind_ticket`). Branch on `team_scoped?`, not `in_repo?`. In the UI a team's tickets are **Tickets** (中文 **工作项**) everywhere, a team repository's tab included; only a personal repository has **Issues**. See docs/ticket_system.md "Repository binding" and docs/repo_permissions.md "Ticket actions".
- Idents are Jira-style `KEY-NUMBER` (`ISSUE-12`): `Ticket#ident` is computed from `ticket_type.ident_key` + `tickets.ident_iid` (allocated on create and on a type change, counted per team + type — team repository issues included, so an ident is unique within its team; per repository + type only for personal-repository issues); there is no ident column — look up one ticket of a team with `Ticket.where_team_ident(team, ident)` / `find_by_team_ident`, batches on an already-scoped relation with `where_idents`, parse with `Ticket.parse_ident`, and preload `ticket_type` wherever idents are listed. The ident regexes live in `Gitskiff::Regex` (`TICKET_IDENT*`). See docs/ticket_system.md "Idents".

---

## CI/CD — Trigger Webhooks, Check Runs, and Merge Gates

Read [docs/cicd_design.md](docs/cicd_design.md) before changing CI/CD integrations, jobs, `check_runs`, the trigger/callback contract, or gate rules. Gitskiff is the hosting side only: it triggers external CI with a signed webhook, receives per-run callbacks, shows results and gates merges; execution lives in the repository's Jenkinsfile. Only four tables exist (`cicd_integrations`, `cicd_integration_repos`, `cicd_integration_events`, `check_runs`); report import, findings, steps, gate overrides and deployment tracking were removed and must not be reintroduced without a new design. The v8 check loop is implemented end to end (S0–S6): team-scoped integrations with send-test and delivery log, repository jobs (checks, events, branch filters, timeout), EventBus-driven triggering (`app/services/event_bus/listeners.rb` → `Cicd::Trigger`, one main run + child check runs, idempotent, superseding), the per-run-token callback endpoint `POST /api/v1/hooks/cicd/runs/:id` (forward-only state machine, timeout sweeps), the PR checks tab with live refresh (custom `cicd_refresh` Turbo stream action), required-check merge gates (`PullRequests::CheckGate` wired into `MergeService`), and the Jenkins side (Shared Library in `integrations/jenkins/shared-library/`, root `Jenkinsfile`, local stack `docker/compose.ci.yml`, seeds via `bin/rails ci:seed`). Not implemented by design — do not "fix" silently: `strict_status_checks` is stored but never read by the gate, commit/branch-list status icons and a failed-required-check notification do not exist. The end-to-end checklist in [docs/jenkins_ci.md](docs/jenkins_ci.md) is the user-run verification of the loop. Never run migrations automatically.

---

## Event Bus — Notifications

All notifications (inbox, email, webhooks, IM) go through `EventBus.publish(key, actor:, subject:, ...)`; never call mailers, hooks or IM clients directly. **Read [docs/event_bus_design.md](docs/event_bus_design.md) before adding events or touching `app/services/event_bus/`, `app/services/dispatcher/` or the `notify_*` tables** — pipeline, tables, registry DSL, event catalog, channels, TODO list.

Rules that always apply:
- Every event key is declared in `EventBus::Registry` and has a publish call; add `event_bus.events.<key>` to both locales.
- Message content comes from the Presenter (`app/services/event_bus/presenters/`) — change it there, not in mail / inbox views.
- Recipient reasons are internal to Fanout; never persist or display them.
- Webhook bodies are the public v1 contract: change them only in `app/serializers/webhooks/v1/`, together with [docs/webhooks.md](docs/webhooks.md) and its payload test; never send account emails.

---

## Coding Conventions

### Team knowledge base storage

Read [docs/knowledge_base_storage.md](docs/knowledge_base_storage.md) before
changing team KB documents. Markdown lives in PostgreSQL `kb_documents`;
`kb_entries.entry_type = 'Document'` resolves to `KbDocument`. Entries
own navigation, ACLs and recycling. Do not initialize hidden Git
repositories for team documents — Gitskiff has no repository wikis. The
KB layer is named `kb` throughout — the `kb` permission resource and its
`*_kb!` policy methods, the `:kb` Markdown pipeline, the `kb_fill` icon —
and no `wiki` name is introduced for it again (the shared Markdown
editor's toolbar texts are `markdown_editor.*`, named after the editor).

### 1. Comments — English only
All code comments (`#`, `//`, `<%#`) must be written in English. Chinese is never allowed in source file comments. This applies to the ENTIRE repository — `app/`, `lib/`, `config/`, `db/`, `golang/` (all Go projects), `docker/`, scripts, Makefiles, and config templates. Documentation files (`*.md`) written for developers must also use English. When writing or editing any comment, always use English regardless of the surrounding context (even when nearby comments or docs are in Chinese).

### 2. Frontend text — i18n required
No hardcoded user-facing strings. Always use `t('key')` / `I18n.t('key')`. Add keys to **both** `config/locales/app.en.yml` and `config/locales/app.zh-CN.yml` (the locale files are split per top-level key — `templates.*`, `kb_notifications.*`, `manuals.*` beside `app.*`; `config/i18n-tasks.yml` lists every file for reading and routes each key family to its file on write, so put a key in the file its family lives in, never in a new file).

**JavaScript has no i18n mechanism of its own.** A Stimulus controller never holds a user-facing literal: the mount point passes the text in as a value — `<div data-controller="x" data-x-failed-message-value="<%= t('common.errors.save_failed') %>">` with `failedMessage: String` on the controller — so the string stays in the locale files like every other one. The fallback texts of a failed request live under `common.errors.*` (reuse a key there before adding one); a controller with many texts takes one hash value (`user_profile_controller` reads `user_profile_i18n_data` from `user_helper`, `kb_tree_controller` its `data-kb-i18n-*` attributes). The confirm dialog's Cancel / OK come from the `<meta name="confirm-labels">` tag that every layout renders (application, repo, admin, profile_settings — a new layout renders it too). A notice raised in the browser is shown with `showFlash(type, message)` from `app/javascript/flash.js` into the shared flash container — never `alert()` (docs/frontend_rules.md §9).

After any change to locale files under `config/locales/`, always run:

```bash
RBENV_VERSION=4.0.10 rbenv exec bundle exec i18n-tasks normalize
```

Also check for gaps and leftovers: `bundle exec i18n-tasks missing` (keys missing in either locale) and `bundle exec i18n-tasks unused` (keys no longer referenced).

**Dynamic keys are registered in `ignore_unused`.** A key built at run time — interpolated (`t("ticket_states.#{key}")`), stored as data (`name_i18n_key`, `tickets.form.updated_*` maps), passed in as a prefix (`shared/_scope_matrix` `key_prefix:`) or read by a gem (Devise, Doorkeeper, ActiveRecord) — is invisible to i18n-tasks. In the same change that introduces it, add its family to `ignore_unused` in `config/i18n-tasks.yml` with a one-line comment naming the call site (narrowest pattern that covers it, e.g. `'tickets.form.updated_*'`, not `'tickets.*'`); remove the entry when the dynamic call goes. This keeps `i18n-tasks unused` at zero, so whatever it reports is genuinely dead and can be removed with `bundle exec i18n-tasks rm <keys>` without re-auditing dynamic call sites.

**Ticket terminology — one word per language, no synonyms.** A team's ticket is **ticket / Tickets** in English and **工作项** in Chinese, in every string (labels, hints, counts, flashes, mails, notifications, API and MCP descriptions). Never introduce another word for it — no "work item", "issue", "task", "item" in English; no 工单, 事项, 任务, 议题, 问题 in Chinese — not even as a stylistic variant, since every synonym drifts further with each translation round. "Issue" / 议题 exists only for personal-repository issues and as the name of the Issue ticket type. Before adding or editing ticket strings, grep both locales (e.g. `grep -in "work item" config/locales/*.en.yml`) and keep the two languages pairwise: ticket ↔ 工作项.

### Frontend rules (§3, §6–§9, §11–§13, §15, §16, §19–§21)

**Before changing anything a user sees — views, helpers that emit markup, CSS, Stimulus controllers, frontend dependencies — read [docs/frontend_rules.md](docs/frontend_rules.md).** The rules there bind like the ones here; in short:

- Reuse the shared components (`app/views/shared/`, `ui_components_helper.rb`) before writing a control (§7); icons only through `remix_icon` (§3).
- Buttons, control heights, font sizes and theme colors come from the shared classes and tokens, never per-page utilities (§8, §12, §15, §16).
- No native `alert` / `confirm` / `prompt` (§9); a confirm message shows its object in bold italic (§6).
- Layouts must survive translations longer than the Chinese text (§11).
- Frontend dependencies are vendored, never loaded from a CDN.

### 4. Migrations — never auto-run
Only generate migration files. The user runs `rails db:migrate` manually. Never run it automatically. (Outside the test environment `db:migrate` ends in `seeder:install`, which seeds a still-empty database with the demo content — `lib/tasks/seeder/install.rake`.)

### 5. Alba serializers
- `include Alba::Resource`
- `attributes :x` for simple delegation, `attribute(:x) { |o| o.x }` for computed values
- No `.to_a` on AR relations — Alba 3 handles collections automatically

### 10. Pagination — all sizes come from `PageSizes`, never ad-hoc

Every pagination size in the app is owned by the `PageSizes` module (`app/lib/page_sizes.rb`) — the single source of truth:

| Constant | Value | Use for |
|----------|-------|---------|
| `PAGE_SIZE_XS` | 3 | teaser lists (previews, "recent N" blocks) |
| `PAGE_SIZE_SM` | 5 | compact lists (releases, milestones, heavy rows like diffs) |
| `PAGE_SIZE_MD` | 10 | medium-density lists (events, dashboard feeds) |
| `PAGE_SIZE_ML` | 15 | roomy row lists (team members) |
| `PAGE_SIZE_LG` | 20 | standard tables (tags, branches) |
| `PAGE_SIZE_XL` | 50 | large datasets (commits, contributors, search results) |
| `PAGE_SIZE_MAX` | 100 | hard per-page ceiling (API / bulk endpoints) |

Rules:
- **Never** define per-controller/per-service page-size constants (e.g. `PER_PAGE = 10`, `HTML_PER_PAGE = 25`), hardcode `.per(20)` / `.first(15)` for pagination, or hand-roll `params[:page].presence || 1` / `(params[:page] || 1).to_i`.
- `PageSizes` is already included at the base layers — `ApplicationController` and `Service::Base` (`app/services/service/base.rb`) — so every controller and service uses `PAGE_SIZE_*` directly (no prefix, no extra `include`). Do NOT re-include it in subclasses.
- **Controllers**: read params via the `page_param` / `per_page_param(default:, max:)` helpers, e.g. `per_page_param(default: PAGE_SIZE_MD)`. A page number outside `ApplicationController` (the API controllers) comes from `PageSizes.page_number(raw)`, the one definition behind `page_param` and `Pageable#page` — never a hand-rolled `[params[:page].to_i, 1].max`.
- **List services**: `include Pageable` (`app/services/pageable.rb`) and paginate with `.page(page).per(per_page)`; it reads `:page` / `:per_page` from the service params. To use a non-default density, have the controller pass `per_page: per_page_param(default: PAGE_SIZE_MD)` into the service params rather than hardcoding a number in the service.
- **Untrusted per-page values must be clamped**: never feed `params[:per_page]` (or any user-supplied size) directly into `.per(...)` — a huge value becomes a DoS vector. Use `clamp_per_page(raw, default: PAGE_SIZE_*)` (instance method wherever PageSizes is included; `PageSizes.clamp_per_page` for plain classes). It clamps into `[1, PAGE_SIZE_MAX]` and falls back to `default` for absent/invalid input. `Pageable#per_page` and `per_page_param` already do this.
- **No magic numbers in pagination expressions** — the `default:` of `clamp_per_page` / `per_page_param` must be a `PAGE_SIZE_*` constant, never a bare number (`default: 15` ✗, `default: PAGE_SIZE_MD` ✓). Arithmetic like the fetch-one-extra-row has-more probe must keep the constant and the offset visibly separate: `.per(per_page + 1)` with `rows.count > per_page` — never pre-bake the offset into the size (`per = clamp_per_page(...) + 1` ✗).
- To adjust a density app-wide, change it once in `PageSizes` — nothing else.

### 14. Time zones — the server is UTC, pages show the viewer's zone

- Everything server-side is UTC: `config.time_zone = 'UTC'`, `ENV['TZ'] = 'UTC'` (`config/boot.rb`), the PostgreSQL session zone (`config/database.yml`), Gitaly commit dates and API / webhook times (ISO 8601 `Z`).
- Use `Time.current` / `Date.current` / `Time.zone.*`, never `Time.now` / `Date.today` / `Time.at` / `Time.parse` (rubocop `Rails/TimeZone` strict, `Rails/Date`).
- Render instants with `local_time_tag(time, format:)` — the `local-time` Stimulus controller converts them to the browser's zone; never `l(time)` / `strftime` a Time in a view. "N minutes ago" is `format: :relative`.
- Day-boundary logic (today / this week / per-day or per-week grouping) uses `viewer_time_zone` (browser zone from the `tz` cookie, UTC fallback), not `Time.zone`.
- Calendar dates — ticket date / datetime fields (date-only pickers) and sprint start / end — are never converted between zones: ticket fields store the day at its UTC midnight (compare with `LocalDay.day_range`), read them with `.to_date`.
- No browser (mail, notifications, exports): show UTC and label it.
- When background jobs run is the one local-time setting: `GITSKIFF_CRON_TIME_ZONE` (`Gitskiff::CronTimeZone`) is appended to the `config/sidekiq_cron.yml` expressions, defaults the backup window's zone, and is the zone of gitaly's daily maintenance hour (`GITALY_MAINTENANCE_START_HOUR`, midnight when unset; `[daily_maintenance] time_zone`). Nothing else reads it — `config.time_zone` and `ENV['TZ']` stay UTC.

### 17. Regular expressions — non-trivial patterns live in `lib/gitskiff/regex.rb`

- Never hardcode a non-trivial format pattern — user input, names, paths, URLs, hosts, idents, ids / digests, keys, Markdown syntax, commit-message commands, anything with lookarounds, nested groups or long alternations — in a model, service, controller, helper, job, view or `lib/` class. Define it once in `Gitskiff::Regex` (`lib/gitskiff/regex.rb`; path and route patterns in `lib/gitskiff/path_regex.rb`, included into it) and use `Gitskiff::Regex::NAME` at the call site — no local alias constant (`PATTERN = Gitskiff::Regex::…`). Reuse an existing constant before adding one (`ONLY_DIGITS`, `GIT_OID`, `SHA256_HEX`, `UUID`, `HOSTNAME`, `LOCAL_PATH` …).
- **Constants only** — no `def foo_regex` accessor methods. Name the constant after what it matches, without a `_REGEX` suffix (`EMAIL`, `REPO_PATH`, `TICKET_IDENT`), with a one-line comment saying what it matches; keep a reusable fragment as a source string (`TICKET_IDENT_KEY`, `PATH_SEGMENT`, `CICD_NAME_SOURCE`) and compose the larger patterns from it. No `.freeze` (regex literals are frozen).
- A pattern completed at run time (team state titles in `Gitskiff::TicketExtractor`, search phrases) composes its fixed pieces from `Gitskiff::Regex` sources; only the runtime part is built at the call site. The file must load without the application (`test/lib/gitskiff/regex_test.rb` runs standalone), so a pattern built from `Settings` or a model's constants stays with that class (`PersonalAccessToken` scopes). A pattern shared with JavaScript keeps one source, checked by `test/lib/gitskiff/regex_test.rb`.
- **May stay inline**: trivial one-offs (`/\.git\z/`, `/[\s,]+/`, `/^Bearer /`, a single-character class); patterns matching our own internal names or third-party message text (operate-log action keys, Rouge token types, Gitaly / git error strings); route constraints in `config/routes/`; boot-time config (`config/settings.rb`, `config/environments/`, initializers); and the GitLab-derived Git layer listed in [docs/attribution.md](docs/attribution.md) (`lib/git_object/`, `lib/gitaly/client/`, `app/git/`, `lib/extracts_path.rb`, `lib/gitskiff/url_blocker.rb`, `submodule_links.rb`, `gpg_key.rb` …), kept close to upstream.

### 18. User manual — reference pages for users live in one place

Explanations users read to understand the product — which role allows what, how a setting behaves, how to connect a tool — go into the user manual (`/manual/:doc`, the Manual tile of the personal namespace rail), never into a settings page that only some users can open.

- **Anatomy of a page**: pages are registered in `Manual` (`app/lib/manual.rb`, groups → pages, the flyout menu is the table of contents) and rendered from the partial `app/views/manual/_<key>.html.erb`. Texts live under `manuals.<key>.*` in `config/locales/manuals.{en,zh-CN}.yml` — one file per locale for the whole manual, routed there by `config/i18n-tasks.yml`; never put manual text into `app.*.yml`.
- **A page that restates a developer document** in `docs/` (named in that document's header note) changes together with it: a rule change updates both.
- **Article pages** are data only — `title`, `intro`, `sections` of blocks (`p`, `ul`, `table`, `code`, `note`; `Manual::ARTICLE_BLOCKS`), rendered by `manual/_article`; both locales keep the same shape (`test/integration/manual_test.rb`).
- **Every link to the manual opens in a new tab**: use `manual_link_to(doc)` (`ManualHelper`: manual icon, the page title, `target="_blank"`) wherever a settings page or form explains itself; a button-styled link keeps `target: '_blank', rel: 'noopener'`.
- **A page that depends on where the user came from** (a repository's kind, the viewer's role) takes it as query parameters, and the place it is linked from passes them (`Repos::SettingsController#roles` → `manual/repo_roles?repo=&role=`).

### 22. Feature map — `docs/features.md` stays in step

[docs/features.md](docs/features.md) maps every user-facing feature to its entry points (Web routes, API v2 `operationId`s) and the test files that cover it, with a status mark and a TODO list of coverage and feature gaps. `bin/rails features:check` keeps it honest: every `test/**/*_test.rb` named there must exist, every file of `test/integration_plan.rb` must be named there, and every API v2 `operationId` must appear there in backticks. Update the file in the same change that adds or renames a feature, an API operation or a test file, and run the check before committing; a new test file goes into the plan (`test/integration_plan.rb`) and into the map together.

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

There are two independent local workflows: `bin/dev` ([docs/development.md](docs/development.md)) and the complete Docker stack (`docker/build-dev.sh`, `docker/compose.sh dev up -d`; [docs/docker_development.md](docs/docker_development.md)). `bin/dev` runs Rails, Sidekiq and the Tailwind watch natively and the Go services — Gitaly, the git gates, lfsd, MCP — in their production images (`gitskiff/<service>:dev`, built by hand with `bin/dev-go build`, the same Linux binaries and entrypoints as a deployment; macOS builds differ in GNU vs BSD tools and are no longer what `bin/dev` runs). The Docker stack starts every service in containers. Only `bin/test` still runs natively built Go binaries (`golang/build-all.sh`). Customer deployments use `docker/compose.sh prod` with external infrastructure by default. Never start either stack to validate changes automatically: existing container entrypoints run migrations. Use `config` validation or the standalone Compose configuration tests instead.

The local default URL is `http://gitskiff.test` (hosts entry, no certificate required); HTTPS with mkcert is optional for Claude MCP testing. `gitskiff.com` is the project demo domain. Customer deployments configure their own canonical domain; see [docs/deployment.md](docs/deployment.md#customer-domains-and-the-demo-environment). Read [docs/development.md](docs/development.md) for matching Rails/ActionCable, optional nginx TLS, Git/LFS, and MCP configuration. Do not hardcode the demo domain for customer deployments or replace deployed URLs/product email identities when editing local host settings.

```bash
bundle install
bin/rails db:create db:schema:load   # db:migrate runs seeder:install on a fresh database (§4)
bin/rails db:seed                    # every file in db/seeds/, in order (ticket presets included)
bin/rails seeder:install             # demo team / tickets / knowledge base, once per database (seeder:demo to add them later by hand)
bin/dev-go build                     # the Go :dev images bin/dev runs (gitaly, git-gate, lfsd, mcp); again after Go changes
bin/dev                              # foreman (Procfile.dev): Rails, Sidekiq, the Tailwind watch native; Gitaly,
                                     #   http-gate / ssh-gate, lfsd, MCP, MinIO, Mailpit, nginx in containers (Jenkins with bin/dev --ci)
```

Without `bin/dev`, the minimum is `bundle exec rails s` plus `bundle exec sidekiq` in a second terminal. Queue weights are in `config/sidekiq.yml`; the recurring jobs in `config/sidekiq_cron.yml`.

Local dev login for manual UI testing: the seeded accounts in [docs/development.md](docs/development.md), or a personal account recorded in the git-ignored `CLAUDE.local.md`.
**Never change any local account's password or credentials** (e.g. via `update_columns(encrypted_password: ...)` or similar) — always reuse the existing credentials.

---

## Architecture Notes

- **PR reviews**: verdicts are computed from append-only `pr_reviews` rows, never stored; `pr_reviewers` is only the assignment. Never add a stored result or rewrite a review — read [docs/pull_request_reviews.md](docs/pull_request_reviews.md) before changing reviews, the review gate or the `outdate_pr_rereview` toggle.
- **Path history**: an old namespace or repository address is an alias of the same id, never a second row — one `namespace_path_histories` row per namespace rename (`NsPathHistory`), one `repo_path_histories` row per repository path rename (`RepoPathHistory`), written inside the saving transaction (`after_update`, `saved_change_to_*?`); a transfer records nothing and drops the repository's aliases, a destroy deletes the rows. `Repo.find_with_namespace` resolves the namespace first (current path, else alias), then the repository by `namespace_id` (current path, else alias); the Rails route constraints still match current paths only, so old addresses resolve for git, not for pages. An address still owned by someone is refused before the save (`Namespace.path_taken?`, `Repo.exists_same_path_with_namespace?` / `can_update_path_with_namespace?`, the `path_free_of_aliases` validation), never taken over — no `disabled` flags, no cascades, no cache, no job. Read [docs/path_history.md](docs/path_history.md) before changing renames, transfers, `NsPathHistory` / `RepoPathHistory`, `Namespace.find_by_path` / `User.find_by_username` or `Repo.find_with_namespace`.
- **Error pages**: 4xx are rendered by Rails (`render_403` / `render_404`, or `ErrorsController` as `config.exceptions_app` for escaped exceptions, any method, HTML or JSON). 5xx are never rendered by Rails in production: it answers with the bare status and the gateway serves the static pages in `docker/nginx/errors/` (`nginx/prod/error_pages.conf`; `/api/` is never intercepted). Development shows the Rails debug page. Details: [docker/frontend-assets.md](docker/frontend-assets.md#6-error-pages)
- **Own CI**: the root `Jenkinsfile` is Gitskiff's own checks for the optional Jenkins stack (`docker/compose.ci.yml`, `docker/Dockerfile.ci`; [docs/jenkins_ci.md](docs/jenkins_ci.md)). The CI/CD job `ci` that `bin/rails ci:seed` creates triggers it; each stage is one check, reports through the Shared Library into the PR checks tab and the merge gate. Started by hand it runs every check and reports nothing. There is no other CI config (no GitHub Actions / GitLab CI), and the file is owned by CODEOWNERS.
- **No `description_json`** on tickets — Markdown editor only, no JSON rich-text structure
