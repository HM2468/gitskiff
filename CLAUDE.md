# Gitskiff

Git hosting platform, independently developed by its author, providing repository management, Ticket tracking, Pull Requests, team management, and CI/CD. Gitaly and a few Git-layer modules (`lib/git_object/`, `lib/gitaly/client/`, `app/git/`) are derived from GitLab CE — see README "Origins and Attribution".

**Main branch**: main

**Documentation**: [docs/README.md](docs/README.md) indexes every developer document; [docs/architecture.md](docs/architecture.md) is the component overview and [docs/frontend.md](docs/frontend.md) the explanatory companion of the frontend rules below (§7–§21).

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

Every frontend dependency — CSS, fonts, JavaScript — is vendored
(`vendor/assets/`, `vendor/javascript/`) so private-network deployments
work offline; versions and the upgrade procedure are in
[vendor/javascript/README.md](vendor/javascript/README.md). Never link a CDN
in a layout or pin a remote URL in `config/importmap.rb` — the image build
fails on it. The gateway image (nginx + the same build's assets) is built
together with the rails image (bake group `web`); ship them as a pair.

### 1. Comments — English only
All code comments (`#`, `//`, `<%#`) must be written in English. Chinese is never allowed in source file comments. This applies to the ENTIRE repository — `app/`, `lib/`, `config/`, `db/`, `golang/` (all Go projects), `docker/`, scripts, Makefiles, and config templates. Documentation files (`*.md`) written for developers must also use English. When writing or editing any comment, always use English regardless of the surrounding context (even when nearby comments or docs are in Chinese).

### 2. Frontend text — i18n required
No hardcoded user-facing strings. Always use `t('key')` / `I18n.t('key')`. Add keys to **both** `config/locales/app.en.yml` and `config/locales/app.zh-CN.yml` (the locale files are split per top-level key — `templates.*`, `kb_notifications.*`, `manuals.*` beside `app.*`; `config/i18n-tasks.yml` lists every file for reading and routes each key family to its file on write, so put a key in the file its family lives in, never in a new file).

**JavaScript has no i18n mechanism of its own.** A Stimulus controller never holds a user-facing literal: the mount point passes the text in as a value — `<div data-controller="x" data-x-failed-message-value="<%= t('common.errors.save_failed') %>">` with `failedMessage: String` on the controller — so the string stays in the locale files like every other one. The fallback texts of a failed request live under `common.errors.*` (reuse a key there before adding one); a controller with many texts takes one hash value (`user_profile_controller` reads `user_profile_i18n_data` from `user_helper`, `kb_tree_controller` its `data-kb-i18n-*` attributes). The confirm dialog's Cancel / OK come from the `<meta name="confirm-labels">` tag that every layout renders (application, repo, admin, profile_settings — a new layout renders it too). A notice raised in the browser is shown with `showFlash(type, message)` from `app/javascript/flash.js` into the shared flash container — never `alert()` (§9).

After any change to locale files under `config/locales/`, always run:

```bash
RBENV_VERSION=4.0.10 rbenv exec bundle exec i18n-tasks normalize
```

Also check for gaps and leftovers: `bundle exec i18n-tasks missing` (keys missing in either locale) and `bundle exec i18n-tasks unused` (keys no longer referenced).

**Dynamic keys are registered in `ignore_unused`.** A key built at run time — interpolated (`t("ticket_states.#{key}")`), stored as data (`name_i18n_key`, `tickets.form.updated_*` maps), passed in as a prefix (`shared/_scope_matrix` `key_prefix:`) or read by a gem (Devise, Doorkeeper, ActiveRecord) — is invisible to i18n-tasks. In the same change that introduces it, add its family to `ignore_unused` in `config/i18n-tasks.yml` with a one-line comment naming the call site (narrowest pattern that covers it, e.g. `'tickets.form.updated_*'`, not `'tickets.*'`); remove the entry when the dynamic call goes. This keeps `i18n-tasks unused` at zero, so whatever it reports is genuinely dead and can be removed with `bundle exec i18n-tasks rm <keys>` without re-auditing dynamic call sites.

**Ticket terminology — one word per language, no synonyms.** A team's ticket is **ticket / Tickets** in English and **工作项** in Chinese, in every string (labels, hints, counts, flashes, mails, notifications, API and MCP descriptions). Never introduce another word for it — no "work item", "issue", "task", "item" in English; no 工单, 事项, 任务, 议题, 问题 in Chinese — not even as a stylistic variant, since every synonym drifts further with each translation round. "Issue" / 议题 exists only for personal-repository issues and as the name of the Issue ticket type. Before adding or editing ticket strings, grep both locales (e.g. `grep -in "work item" config/locales/*.en.yml`) and keep the two languages pairwise: ticket ↔ 工作项.

### 3. Icons — `remix_icon` helper only
Never hardcode `<i class="ri-*">` in views. Always:
1. Register a semantic key in `app/helpers/ui_icons_helper.rb` → `REMIX_ICONS` hash (e.g. `:ticket`, `:branch`)
2. Use `<%= remix_icon(:key) %>` or `<%= remix_icon(:key, extra_class: '...') %>` in views
3. Extra HTML attrs: `remix_icon(:key, extra_class: '...', data: { foo: 'bar' })`
4. Check for an existing semantically-similar key before adding a new one.

### 4. Migrations — never auto-run
Only generate migration files. The user runs `rails db:migrate` manually. Never run it automatically. (Outside the test environment `db:migrate` ends in `seeder:install`, which seeds a still-empty database with the demo content — `lib/tasks/seeder/install.rake`.)

### 5. Alba serializers
- `include Alba::Resource`
- `attributes :x` for simple delegation, `attribute(:x) { |o| o.x }` for computed values
- No `.to_a` on AR relations — Alba 3 handles collections automatically

### 6. Second-confirm dialogs — object in bold italic
Never wrap the operation object in quotes (`"%{name}"` / `「%{name}」`) in confirm messages. Always render it as bold italic:

1. Put the markup in the locale value, and name the key with an `_html` suffix so Rails marks it html-safe and auto-escapes interpolated values:
   ```yaml
   # app.en.yml / app.zh-CN.yml
   confirm_delete_html: Are you sure you want to delete <em><strong>%{name}</strong></em>?
   ```
2. In views, pass the raw value — do NOT pre-escape with `ERB::Util.html_escape` (double-escaping bug) and do NOT wrap it with markup helpers:
   ```erb
   t('...confirm_delete_html', name: tag.name)
   ```
3. Two supported implementations, both render HTML bodies:
   - Dialog partial: `render 'shared/second_confirm', title:, message: t('..._html', ...)`
   - Turbo form confirm (custom dialog from `app/javascript/application.js`): `form: { data: { turbo_confirm: t('..._html', ...) } }` or a JSON payload `{ title:, body: }`
4. Never use `data: { confirm: }` / `data-confirm` — nothing handles it (no Rails UJS). Always use `turbo_confirm`.

**Flash messages.** Render the operation target in bold italic (`<em><strong>…</strong></em>`) across success, error, and informational flashes. The shared Rails and JavaScript flash renderers convert paired quotation delimiters around target names into this emphasis and escape the text. Use those renderers for new flashes and pass localized plain text. Keep apostrophes that are part of a word or name.

### 7. Reuse shared view components — never re-implement
Before writing any form control or common UI element, check `app/views/shared/` and `app/helpers/ui_components_helper.rb` for an existing component. Known components:

| Need | Use |
|------|-----|
| Single date input | `render 'shared/date_picker', name: 'model[field]'` — never a raw `<input type="date">` or manual flatpickr. Locals: `value` ("YYYY-MM-DD"), `placeholder`, `alt_input_class`, `append_to_closest_dialog` (true inside a `<dialog>`) |
| Date range | `render 'shared/date_range_picker', ...` |
| Dropdown menu (any trigger opening a floating panel) | `render layout: 'shared/dropdown', locals: { trigger:, menu_class:, … } do %> rows <% end` — the one shell: the `dropdown` controller's wrapper, the captured trigger and the `.dropdown-menu` panel; `search: { placeholder:, data: }` adds the filter row on top (`shared/_dropdown_search`), the only difference between a searchable menu and a plain one. `ui_dropdown` and `ui_select_dropdown` render through it. Never write `data-controller="dropdown"`, a `data-dropdown-target="menu"` panel or a filter row by hand, and never give a panel its own background, border, shadow or row hover (locals are listed in the partial; menus built in JavaScript use the same `.dropdown-menu` / `.dropdown-item` classes) |
| Select dropdown | `ui_select_dropdown name:, options:, selected:` helper |
| Search box (every search / filter text input: a list page's search, a dropdown menu's filter, a picker panel, a file-tree filter) | `render 'shared/search_form', url:, hidden:, placeholder:` — a GET form with the page's other query parameters, sent after a pause in typing and on Enter; `render 'shared/search_box', name:, value:, placeholder:` — the box alone (`submit: true` only when it sits in a GET form it should send; `name: nil` for a box only read in the browser); `render 'shared/search_clear_btn', value:, extra_class:` beside the input of a menu's own filter row. Never hand-roll a debounce, an `input->…#search` action, a clear button or a bare `<input type="search">` (§19) |
| File tree (the pane beside a page's content — a search box on top, tree rows under it: the repository file tree on `repos/trees/show` and `repos/blobs/show`, the knowledge base's tree and its flat lists) | The classes of `modules/file_tree.css`: `aside.file-tree-pane` (the `sidebar-resize` target, `min` 200 / `max` 480; 288px by default), `div.file-tree-search` around a `shared/search_box`, the scrolling lists as `.file-tree`, every row as `.file-tree-row` with its depth in `style="--file-tree-depth: N"` (a row that opens nothing adds `.file-tree-row--static`), the icon `.file-tree-icon` and the name `.file-tree-name`; the handle is `render 'shared/file_tree_resize_handle', label:`; the open file / document is `.is-selected` (with `aria-current`). Only the folder color differs between the trees: `.repo-folder-*` / `.kb-folder-*` (§15) on the folder's icon and name. Never give a tree rows of its own (utility-built rows, a per-tree padding, indent or search input); rows built in JS (`repo_sidebar_controller`, `kb_tree_controller#_buildNode`) use the same classes as their partial |
| User select (single/multiple, searchable, avatar chips) | `render 'shared/user_dropdown_list', input_name:, mode:` + either `users:` (lean `[{id:, name:, avatar_url:}]` array, local filter) or `remote_url:` (JSON endpoint with q/page, infinite scroll). Submits comma-separated user ids |
| Informational banner (system usage notes) | `render 'shared/info_banner', message:, extra_class:` — sky style; use `full_width: true` for page-level notices so they align with the page content (§13). The default `max-w-3xl` cap is for local hints. |
| Empty state | `render 'shared/empty_state', icon:, title:, description:` — optional `icon_class:` (classes replacing the icon's default `text-5xl text-gray-300`, e.g. a tinted badge) and `content:` (a pre-rendered block under the description, such as the compare page's list of refs to pick) |
| Phase column (a not_started / progressing / resolved / rejected board column) | `section.phase-column` > `header.phase-column-header.phase-<phase>` > `h?.section-title.phase-column-title` with a bare `ticket_phase_tag(phase)` and an optional `span.phase-column-count`, then the cards in `.phase-column-list` (`modules/shared.css`; the sprint board and the ticket states page). The page only supplies the grid around the columns and the card padding — never hand-roll the framed column, the tinted band, the tag wrapping or the count pill, and never pass an extra class to the tag. The band's tint alone (a surface plus the matching ink, no layout) is `.phase-tint`: the icon rail carries it, mixing `--app-rail-tint` into `--app-sidebar-bg` (§15) |
| Frosted-glass card (a ticket card / row on a phase column or a tinted pane, an icon-rail tile) | `.glass-card` (static; also the rail's items) or `.sprint-card` (lifts on hover) — the translucent surface, frame, shadow and `rounded-md` corners are in the class; the padding stays in the markup (`px-3.5` keeps the text flush with the column header). A dark surface retints it through `--glass-bg` / `--glass-top-edge` / `--glass-frame` set on the card (the dark rails — navy, forest, charcoal — in `themes.css`) |
| Flyout menu (the secondary navigation beside the icon rail in the application / profile_settings layouts) | Not a column of the layout but a flyout of the rail: the shell mounts `flyout-menu` + `sidebar-resize`, the menu is `#gs-flyout-menu` (`shared/team_flyout_menu`, `shared/user_flyout_menu`) holding one panel per tile of the rail — `render layout: 'shared/flyout_menu_panel'`: the tile's wording for a title, the rows inside `.gs-flyout-menu-scroll`, keyed to its tile by `data-flyout-menu-scope` — every tile's menu is rendered on every page of its namespace (the rail and the menus share `namespace_rail_items`; the data is `FlyoutMenus`, reached as `flyout_menus` in a controller or view), the page's own shown and the others `hidden` until the pointer rests on their tile, as a flyout a card beside the tile whose menu it shows, as tall as its rows, on the rail's own ground (the `--app-flyout-menu-*` tokens, so it follows every theme). Rows come from `render 'shared/flyout_menu_nav', items:, active_sub:` (`a.flyout-menu-tab.selected-tab` is a frosted-glass tile with the open tab's color bar on its right edge; only the page's own menu has a selected row) — and nothing else: every layout menu holds its title (the flyout menu only) and tabs, never a caption, a group heading or any other text that is not a tab (the repository settings and insights panels included, which have no title); lists that were told apart by a caption sit a gap apart and keep its wording as the nav's `aria_label:`. The user's Workspaces menu is the one menu with a control besides its rows: the header's namespace list (`FlyoutMenus#workspaces`, described by `namespace_list_entries`, the personal workspace first) under the shared search box, which narrows the rows in the browser (`list-filter` on a wrapper inside the panel; a row is matched by its `data-search`); a row takes an `avatar:` and a `hint:` in place of its icon and count. Hover intent on the rail opens it, the card follows the tile under the pointer, it folds once the pointer and the focus have left, it stays across Turbo visits, and its width is dragged at the card's right edge; without a hover or below 768px it is the in-flow column. Never size it, place it or color it in a view, and never hand-roll its hover, carry-over or highlight motion — change the controller / `modules/shell.css` "Flyout menu" (Architecture Notes below) |
| On/off switch (boolean field) | `render 'shared/switch', name:, checked:, label:, data:` — submits `1`/`0` (hidden fallback). Where a form builder / custom input is needed, inline a `peer sr-only` checkbox followed by `<span class="switch-track"></span>` — never re-type the track utilities. Checked colors (switches, checkboxes, radios via inherited `accent-color`) come from `--control-accent`; never put `accent-*` / `text-*` / `peer-checked:bg-*` colors on a control |
| Confirm dialog | `shared/second_confirm` partial or `turbo_confirm` (see §6) |
| Command or snippet to copy | `shared/code_block`. See §21 for rendering and palette rules. |
| Submenu inside a dropdown (e.g. avatar menu → Language / Theme) | `data-controller="submenu"` with a `trigger` button and a `panel` (`submenu_controller.js`: hover intent, close grace period, sibling switch delay, click / keyboard toggle) — never a CSS `group-hover` submenu, which drops as soon as the pointer slips out |
| A menu on the rail's ground (the header's create (+) menu only; the account menu and its Language / Theme panels are light dropdowns) | `menu_class: 'dropdown-on-rail'` on the `ui_dropdown` — the flyout menu's card as a floating menu: its ground, inks, hover wash and selected tile (the frosted tile with the right-edge color bar) come from the `--app-flyout-menu-*` tokens, so it follows every theme and its rows carry no color utility (icons `dropdown-item-icon` + a size utility, rules `dropdown-divider`). Every other dropdown keeps the light `.dropdown-menu` surface |
| Avatar | `render 'shared/avatar', subject:, size:, link:` |
| Avatar with its upload control (the general settings page of a team and of the user: the column at the right of the Profile details form) | `render 'shared/avatar_editor', subject:, upload_url:` — the avatar with the Change avatar button and the format hint stacked under it (`avatar_upload_controller` opens the picker and submits the chosen file). It lives on the settings page only, never in the flyout menu (a hover flyout, which shows no avatar); the upload endpoint's turbo stream replaces `#settings-avatar-editor` and redraws the header's avatars |
| Any button (`<button>`, `button_to`, or a `link_to` styled as a button) | `.btn` + `.btn-{sm,md,lg}` + one variant, or the `ui_button` / `ui_button_class` helper — full rules and the variant list in §16. Never hand-roll `border` + `px-*` + `py-*` + `rounded-*` on a button — that's how button heights drift out of sync across pages. `.btn` always reserves a 1px transparent border, so bordered and borderless variants render at the same height. |
| Icon-only square button (copy/edit/delete/download/close triggers) | `.btn-icon` + `.btn-icon-{sm,md,lg}` + one icon variant (§16). Exempt: `markdown-editor-toolbar-btn`, `pagination-btn`, `diff-file-action-btn` — those are intentionally separate systems, don't migrate them to `.btn-icon`. |
| Copy icon with "Copied" feedback | `render 'shared/clipboard_btn', text: (or url:)` — tooltip, copied label and icon size come from the partial; never hand-roll a copy `<button>` + `tooltip-tip`. |
| Edit pencil with a tooltip | `render 'shared/edit_btn', tooltip:, data: { action: }` — the pencil counterpart of `shared/clipboard_btn` (md ghost button, `text-lg` icon); `href:` renders a link instead, `extra_class:` for layout only, `tooltip_extend: :left | :right` when the control sits at an `overflow-hidden` container's edge (a centered tip would be clipped). Pass the full wording as `tooltip:` (e.g. "Edit description"), it is the `aria-label` too. |
| Save / Cancel actions | One canonical pair of keys: submit `t('common.save')`, cancel `t('common.cancel')` — generic UI wording always reuses the existing `common.*` keys (don't reinvent the wheel, never mint per-page save/cancel duplicates). **Dialogs**: bottom footer right-aligned, `[Cancel btn-secondary btn-md]` `[Save btn-primary btn-md]`, `flex justify-end gap-3` (canonical footer: `flex justify-end gap-3 px-6 py-4 border-t border-gray-100`). **Page forms** (full pages + inline collapse forms): bottom row left-aligned (`flex flex-wrap gap-3`), `[Save btn-primary btn-md]` `[Cancel btn-secondary btn-md]`. Create and edit both say Save — no create/edit label switching. Verb submits keep their verb (Send test, Add members, Generate token, Commit, Transfer, Delete, Change namespace, Submit review, Save draft…) but follow the position rules. Inline comment/reply edit rows keep their own compact btn-sm sizing. |

### 8. Unified control height — never hardcode heights on inline controls

All single-line controls (buttons, icon buttons, text inputs, selects, dropdown triggers, search boxes) share one height system, defined by three CSS variables in the `:root` block of `app/assets/tailwind/modules/tokens.css`:

```css
--control-height-sm        /* 26px */
--control-height           /* 30px — md, the default */
--control-height-lg        /* 34px */
--control-height-textarea  /* 78px — every multi-line field (3 text rows) */
--input-max-width          /* 48rem — the one field measure, never full-bleed */
```

Classes already wired to these variables: `.btn` (+ `.btn-{sm,md,lg}`), `.btn-icon-{sm,md,lg}`, `.form-input` (single-line only; textareas get `--control-height-textarea`, `select[multiple]` keeps natural height), `.form-textarea`, `.search-box`. Every multi-line input is one height site-wide, regardless of its `rows` attribute; the auto-resize comment boxes opt out with `!h-auto`, and code-editor hosts (CodeMirror textareas) are a separate system. Every text field and textarea also stops at `--input-max-width` instead of stretching full-bleed — narrower containers (dialogs, panels) keep filling their own width, so never wrap an input in a per-page width hack (`w-1/2`, `w-96`); form columns use `max-w-3xl`.

Rules:
- **Never** put `h-8` / `h-9` / `h-10` / `py-*` on any inline control in a view. Height comes from the class (`.btn`, `.form-input`, `.search-box`); adjust size with the `sm`/`md`/`lg` variants only.
- Dropdown trigger buttons must use `form-input` or `btn btn-md dropdown-trigger` — never hand-roll `border + px-* + py-*` triggers. Every `.form-input` / `.form-textarea` carries the one base look: the filled flat surface (idle `#eef1f4`, hover `#e4e9ef`, focus opens to white with the shared 3px ring — the `--input-*` tokens of §15, values in `modules/tokens.css`, rules in `modules/forms.css`). `form-input-borderless` is a legacy no-op next to `form-input`; it remains only for non-input control surfaces (wrapper divs around a bare inner input, dropdown trigger rows).
- If a one-off container must match control height and no class fits, use the arbitrary-value utility `h-(--control-height)` — still driven by the same variable.
- Filter/search inputs **inside** dropdown panels (`.dropdown-filter`, user-select panel search) are not inline controls — leave their own sizing alone.
- To retune heights app-wide, change the three variables — nothing else.

### 9. No native browser dialogs — always use in-page `<dialog>` partials

Never use `window.prompt()`, `window.alert()`, or `window.confirm()` in JS. They render unstyled browser chrome (shows "site says…"), can't be styled or i18n-formatted, and break the confirm-dialog conventions in §6. Instead:

- **Confirmations**: `shared/second_confirm` partial or `turbo_confirm` (see §6); for JS-driven dynamic content, render a `<dialog>` partial with a message target the controller fills in.
- **Text input / forms**: render a `<dialog>` partial (modal pattern: `data-controller="modal"` + `dialog#showModal()`, or controller-managed targets) with `.form-input` fields.
- Dialog markup convention: `rounded-xl border border-gray-200 shadow-xl backdrop:bg-black/40`, backdrop click closes (compare `repos/tags/_new_tag_modal.html.erb`, `teams/knowledge_bases/_create_dialog.html.erb`).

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

### 11. Design for long translations — never size UI around Chinese text

Layouts are often eyeballed in Chinese, where labels are 2–4 characters. The same label in English is typically 2–3× wider, and German / Russian can be wider still (e.g. "Sprint planning" / "Планирование спринта" vs 迭代规划). Every UI text slot must survive the longest likely translation:

- **Narrow containers** (the flyout menu, `--app-flyout-menu-width` = 15rem and draggable; sidebars, dropdown menus, table cells): never place more than **two** text-bearing boxes side by side; put action links, filter cards and nav items **one per row**, full width (icon + label + optional count/chevron).
- **Labels must not silently truncate**: UI labels (buttons, nav items, headings, card titles) wrap (`min-w-0 flex-1 break-words`) rather than `truncate`. Reserve `truncate` for user-supplied data (names, titles, paths) and always add a `title=` tooltip there.
- **Line breaking is global**: `body { overflow-wrap: break-word }` in `app/assets/tailwind/modules/base.css` wraps text at spaces and breaks only over-long words / URLs. Never add `break-all` to prose (names, descriptions, emails, links) — it splits ordinary words mid-word; it is only for spaceless strings (fingerprints, hashes).
- **Buttons and badges**: no fixed widths (`w-24` etc.) on anything that contains text; let them size to content (`.btn` padding) and allow the row to wrap (`flex-wrap`).
- **Grids of text cards**: only use 3+ columns when the container is wide (main content area); in side panels use `grid-cols-1` or at most `grid-cols-2` with short numeric content.
- When reviewing a layout, mentally substitute the English label and a ~40% longer Russian one; if either would clip or overflow, redesign.

### 12. Typography — every font size and family lives in `modules/typography.css`

All font sizes and families are defined once in `app/assets/tailwind/modules/typography.css`; everything else (views, helpers, JS templates, `repo.css` / `diff.css` / `api_doc.css`, the other modules) only references them. CSS structure: `app/assets/tailwind/application.css` is a pure import manifest — the design system lives in `app/assets/tailwind/modules/` (typography, base, prose, tokens, themes, chrome, file_tree, forms, dropdown, navigation, shared, list_dividers, buttons, tooltips, editor, shell), and import order is the cascade order of the compiled sheet.

- **Tokens** — the `@theme` block: `--font-mono`, plus custom sizes on top of the default Tailwind scale (`text-xs` 12px, `text-sm` 14px, `text-base` 16px, `text-xl` 20px …):

  | Token → utility | Size | Use for |
  |-----------------|------|---------|
  | `text-2xs` | 10px | glyphs inside tiny fixed-size shapes only: counter badges, avatar initials, 16px help circles, chart axis labels |
  | `text-code` | 13px | code: diffs, blame, file views, code tables |
  | `text-code-block` | 14px | Markdown code blocks (`.markdown-code-block`) |
  | `text-dropdown-caret` | 19.6px | the dropdown trigger caret (`i.dropdown-caret`) |
  | `text-inline-code` | 0.85em | inline code / code blocks relative to surrounding text |
  | `text-prose` | 15px | Markdown body (`.prose`) |
  | `text-display` / `text-display-lg` | 40px / 88px | brand wordmark (auth / landing page), error codes |

- **Text roles** — component classes; use them instead of repeating the utilities:

  | Text | Class |
  |------|-------|
  | Page title (top `h2` of a page) | `.page-title` |
  | Section / card / dialog title | `.section-title` |
  | Auth page heading (sign in / sign up / password) | `.auth-title` |
  | Error page status code | `.error-code` |
  | Form field label | `.form-label` |
  | Help text under a field / field error | `.form-hint` / `.form-error-msg` |
  | Body text, table cells, list rows, option / checkbox labels | `text-sm` |
  | Metadata, badges, timestamps, small group captions | `text-xs` |

Rules:
- **Never** use arbitrary sizes (`text-[11px]`, `text-[0.8rem]`) or inline `style="font-size: …"` / `font-family` in views, helpers or JS templates — use a utility, token or role class. A size that doesn't fit the scale gets a new token in `@theme` first.
- CSS files other than `modules/typography.css` use `var(--text-*)` / `var(--font-mono)`, never literal `px` / `rem` sizes or font stacks. Relative `em` sizing is only allowed through `--text-inline-code`.
- `text-xs` is for secondary information only — never for labels, primary content or anything the user must read to fill a form; `text-2xs` never for readable text.
- Control text sizes come from the control classes (`.btn-*`, `.form-input`), see §8.
- Exempt: mailer views (`app/views/dispatcher/mailer/`, `layouts/*mailer*`) — email clients need inline styles; SVG illustration attributes (`<text font-size=…>` in error-page artwork); icon-font declarations (`font-family: remixicon`).
- To retune typography app-wide, change the tokens / role classes in `modules/typography.css` — nothing else.

### 13. Page maximum width

Page containers globally use Tailwind's `max-w-7xl` for their maximum width. Do not hardcode pixel values or introduce a different page maximum width for an individual feature. Left and right whitespace adapts to the available screen width; this rule does not prescribe fixed padding or margins.

### 14. Time zones — the server is UTC, pages show the viewer's zone

- Everything server-side is UTC: `config.time_zone = 'UTC'`, `ENV['TZ'] = 'UTC'` (`config/boot.rb`), the PostgreSQL session zone (`config/database.yml`), Gitaly commit dates and API / webhook times (ISO 8601 `Z`).
- Use `Time.current` / `Date.current` / `Time.zone.*`, never `Time.now` / `Date.today` / `Time.at` / `Time.parse` (rubocop `Rails/TimeZone` strict, `Rails/Date`).
- Render instants with `local_time_tag(time, format:)` — the `local-time` Stimulus controller converts them to the browser's zone; never `l(time)` / `strftime` a Time in a view. "N minutes ago" is `format: :relative`.
- Day-boundary logic (today / this week / per-day or per-week grouping) uses `viewer_time_zone` (browser zone from the `tz` cookie, UTC fallback), not `Time.zone`.
- Calendar dates — ticket date / datetime fields (date-only pickers) and sprint start / end — are never converted between zones: ticket fields store the day at its UTC midnight (compare with `LocalDay.day_range`), read them with `.to_date`.
- No browser (mail, notifications, exports): show UTC and label it.
- When background jobs run is the one local-time setting: `GITSKIFF_CRON_TIME_ZONE` (`Gitskiff::CronTimeZone`) is appended to the `config/sidekiq_cron.yml` expressions, defaults the backup window's zone, and is the zone of gitaly's daily maintenance hour (`GITALY_MAINTENANCE_START_HOUR`, midnight when unset; `[daily_maintenance] time_zone`). Nothing else reads it — `config.time_zone` and `ENV['TZ']` stay UTC.

### 15. Color themes — chrome and button colors come from tokens only

Themes: `paper` (default, warm white and black — guests and the sign-in / sign-up pages included), `classic` (the original look, the `:root` token values), `airy` (light blue-tinted chrome), `sage` (mist green), `navy` (dark icon rail), `forest` (dark green icon rail), `charcoal` (near-black icon rail with acid green) — the header bar stays light in all of them: white in `classic`, the theme's own light tint in the others. Every value lives in `app/assets/tailwind/modules/`: the `:root` block in `tokens.css` is classic, the `html[data-theme="…"]` blocks in `themes.css` override it.

- **What a theme may change**: only the chrome tokens (`--app-*`: icon rail, flyout menu, content canvas and the header's `--app-header-*` family — its light tint and the open tab's selected pair, see the next bullet), the button tokens (`--btn-*`, §16, which `--control-accent` — switches, checkboxes, radios — follows), the input tokens (`--input-*`: the filled form-control family — idle fill, hover step, focus background and ring, disabled surface; the error edge and input text colors stay semantic), the tooltip tokens (`--tooltip-tip-*`: the short hint's dark pill; `--tooltip-card-*`: the light card of long text, tinted by the theme through `tokens.css`) and the folder tokens (`--repo-folder-*` / `--kb-folder-*`). Folder icons and names in repo trees / listings and knowledge-base trees use `.repo-folder-icon` / `.repo-folder-name` (tree) / `.repo-folder-row-name` (listing) and `.kb-folder-icon` / `.kb-folder-name` — never a color utility or hex; repo folders stay the blue family and KB folders the amber family in every theme. Repository source views use the scoped `--code-*` and `--syn-*` palette in `.code-theme`. Markdown surfaces and embedded code follow §21. Form input surfaces retint through the `--input-*` family in `modules/forms.css`. The primary link color `--color-primary` and the semantic colors (`--color-success` / `-danger` / `-warning`) stay the same in every theme.
- **The header stays light in every theme — the theme's lightest tint, never its dark rail color**: the header bar (`#gs-header`) is a light bar in all seven themes: white in `classic` (the `:root` values in `tokens.css`), and in every other theme the lightest step of its hue. The theme block sets `--app-header-bg`, `-border`, `-hover-bg`, `-control-bg` and `-control-hover-bg` as one ramp, a step apart so hover and the filled controls still read on the bar — never the rail's own tone, which is too deep to leave a visible hover step (sage's leaves 1.03:1) — and darkens `--app-header-fg-muted` (to gray-600) and `--app-header-link-hover` (to `--color-primary-hover`) by one step, because gray-500 and `--color-primary` fall below 4.5:1 on a tint. The inks stay dark, so the bar is still the place for plain text. `navy`, `forest` and `charcoal` darken the icon rail and its flyout menu alone — a dark rail never takes the header with it. Nothing scoped to `#gs-header` recolors the brand wordmark. The open repository tab is the one selected state on the bar and follows the theme through the header's own selected pair, `--app-header-selected-bg` / `-fg`: `:root` points them at the flyout menu's `--app-flyout-menu-selected-*` (classic and the light themes take that wash and ink as they are), and `navy`, `forest` and `charcoal` — whose flyout is dark with a light ink — set a dark ink of their hue for the light bar (navy its wash too, since the flyout's is white). Do not give a theme a dark header bar — forest and charcoal had one and it was removed on purpose. A light accent (forest's green) takes a dark `--btn-accent-fg`; everything that sits on the accent — the primary button, the checked switch's knob, a filled trigger's caret — reads that token instead of a literal white, and danger keeps its own `--btn-danger-fg`.
- **Chrome markup carries no colors**: never put color utilities (`text-gray-*`, `bg-*`, `hover:bg-*`, `border-*`) on the header bar, the rail (`#gs-namespace-sidebar`), the flyout menu or the content canvas. Header bar elements use the token utilities (`text-(--app-header-fg)` / `-fg-muted` / `-fg-faint`) and `.gs-header-control` (+ `.gs-header-control-filled`) for its buttons; the repository tabs (`.repo-nav-tab`, `repo.css`) and the status chips (`.gs-header-chip`) read the same tokens in their idle and hover pills, the open tab a frosted-glass tile in the `--app-header-selected-*` pair (the flyout menu's selected look — lit top edge and hairline frame; the frame is inset because the nav clips at its edges and the row's first tab sits flush with the left one) — never an underline on the header. Dropdown menus opened from the header stay light and use the normal classes, except the create (+) menu, which opens on the rail's ground (`dropdown-on-rail`, §7): it reads the `--app-flyout-menu-*` tokens and carries no color utility either. Rail icons inherit `currentColor` — no color on `remix_icon` / `svg_icon` there.
- **Light-on-dark is scoped**: a token that only works on a dark surface (e.g. the inverted white tooltip pill inside `.code-theme`, the dark glass of the rail's tiles and of the flyout menu's and the create menu's selected rows on navy, forest and charcoal) is overridden inside that surface (`html[data-theme="…"] .code-theme { … }`), never globally — auth and landing pages reuse the same classes on light ground.
- **Storage — same as the locale**: `Users::ThemeService` (Redis key `user-theme:<user_id>`, 7-day TTL, unknown / missing → `paper`), `ThemesController#update` at `PATCH /theme`, `ApplicationController#current_theme` (helper; guests get `classic`). Every HTML layout renders it server-side as `<html lang="…" data-theme="<%= current_theme %>">`, so pages load in the right colors without a flash — a new layout must do the same.
- **Front-end selection**: the avatar menu's Theme submenu in `layouts/_header.html.erb` (same hover structure as the Language submenu) lists `Users::ThemeService::AVAILABLE_THEMES`; the current one carries `.selected`. `theme_controller.js` PATCHes the choice and, on success, sets `document.documentElement.dataset.theme` and moves `.selected` — no reload (unlike the locale, a theme only swaps CSS variables). Never read or switch the theme anywhere else (no localStorage, cookies or per-page toggles).
- **Contrast**: every token pair of every theme is checked — text ≥ 4.5:1, icons and control borders ≥ 3:1 — before it ships.
- **Adding a theme**: a token block in `modules/themes.css` (chrome + flyout menu + button + input tokens; a dark rail also sets the header's selected pair for the open repository tab — at least `--app-header-selected-fg`, a dark ink of its hue, and `-bg` too when its flyout's wash would vanish on the light bar), an `AVAILABLE_THEMES` entry, `layouts.header.themes.<id>` in both locales, and the contrast check. A theme with a dark rail retints the rail's glass tiles — the dark-glass rule's selector list takes `#gs-namespace-sidebar .glass-card`, `#gs-flyout-menu` and `.dropdown-on-rail` (the create menu's selected tile) — and sets the flyout menu's own ground and inks (`--app-flyout-menu-*`: the rail's tone, light inks, the selected tile's ink like the selected rail tile; the create menu follows by reading the same tokens). Its header block follows the rule above: the lightest tint of its hue, never the dark rail color.

**Tab hover.** Every tab darkens its ground (`--tab-hover-bg`) on hover and draws no underline; an underline marks the open tab only. Use `.code-page-tab`, `.repo-ref-link`, `.repo-nav-tab` or `.tab-active` / `.tab-inactive` (`modules/navigation.css` "Tab hover") and never add `hover:*` utilities to a tab.

### 16. Buttons — one shared system, colors only from `--btn-*` tokens

Every button in the app — `<button>`, `button_to`, `f.submit`, `button_tag`, a `link_to` or JS template styled as a button — uses the shared classes in `modules/buttons.css`, or the `ui_button` / `ui_button_class` helper (`app/helpers/ui_components_helper.rb`) that emits them. Nothing else defines button colors, so a theme switch recolors all of them at once.

- **Structure**: text buttons are `.btn` + a size `.btn-{sm,md,lg}` + exactly one variant; icon-only buttons are `.btn-icon` + `.btn-icon-{sm,md,lg}` + exactly one icon variant. Heights come from the control-height variables (§8) and never change per variant or theme; layout utilities (`w-full`, `ml-auto`, `mt-*`, `absolute …`, `flex-shrink-0`) are fine.
- **Text variants**:

  | Variant | Use for |
  |---------|---------|
  | `btn-primary` | the one main action of a view or dialog (at most one per screen region) |
  | `btn-secondary` | accent outline: cancel, the alternative next to a primary |
  | `btn-outline` | neutral bordered: toolbar actions, "Add file", unselected filter tabs |
  | `btn-subtle` | neutral filled: inline "Add …" rows in forms |
  | `btn-tint` | accent tint: inline counters that link to a view ("3 commits") |
  | `btn-ghost` | no chrome until hover: low-emphasis and dropdown triggers in toolbars |
  | `btn-black` | strongest neutral: the selected tab of a segmented filter |
  | `btn-glass` | a filter chip on a glass ground (the inbox and shared filter rows, the merge box's secondary actions): the `glass-card` surface with the header bar's control ink and hover wash; modifiers `btn-glass-selected` (the active chip, on the header's selected tile), `btn-glass-danger` (destructive), `btn-glass-accent` (the selected ink) |
  | `btn-danger` / `btn-danger-outline` | destructive actions (filled for the confirming step) |

  Split buttons: the arrow segment adds `btn-split-end`; a filled trigger's caret is a bare `dropdown-caret` — it inherits the button's ink (the `forms.css` rule for primary / black / danger). Never add `text-white` to a caret or anything else on an accent surface: forest's accent takes a dark `--btn-accent-fg`, and only the tokens follow the theme.
- **Icon variants**: `btn-icon-ghost` (default: copy, edit, menu, and every dialog / modal close button as `btn-icon btn-icon-sm btn-icon-ghost`), `btn-icon-on-dark` (dark terminal-style blocks), `btn-icon-outline` (bordered, beside form rows), `btn-icon-strong-outline` (dark bordered add / reorder controls), `btn-icon-danger` (destructive). Modifier `btn-icon-hover-danger` keeps a remove / delete button quiet until hovered. Icon-only buttons always have an `aria-label` (and usually a tooltip).
- **Never on a button**: color utilities (`bg-*`, `text-*`, `border-*`, `hover:*`, `focus:ring-*`), inline `style` colors, a hand-rolled `rounded` + `px-*` + `py-*` combination, or a per-file CSS rule with its own hex values. Third-party widgets restyled in CSS (e.g. Swagger's dialog buttons) read the `--btn-*` tokens too.
- **States are built in**: disabled → `disabled` attribute (opacity + not-allowed cursor; hover is suppressed), keep the same variant — never swap in gray classes for a disabled look. Focus shows a `:focus-visible` outline from the shared rule — never remove it. A pending submit shows the `[data-submitting]` spinner (`data-debounce` forms, `app/javascript/lib/debounce.js`).
- **Missing a look?** Add a variant — the rule in `modules/buttons.css`, its `--btn-*` tokens in `modules/tokens.css` (`:root`) and `modules/themes.css` with values for every theme, a line in the tables above and in the `ui_button` doc comment — instead of styling a single button.
- **Exempt systems** (keep their own classes, don't migrate): `markdown-editor-toolbar-btn`, `pagination-btn`, `diff-file-action-btn`, the Markdown code-block / diagram toolbars on code surfaces, and header bar controls (`.gs-header-control`, §15).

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

### 19. Search boxes — one controller, the same behavior everywhere

Every search or filter text input — a list page's search, the filter row of a dropdown menu, a picker panel, a file-tree filter — is driven by the one `search-box` controller (`app/javascript/controllers/search_box_controller.js`): type, pause, search. Auto-submitting, clearing and the keys are its job, globally; page code only shows the results. Never hand-roll a debounce, an `input->…#search` / `#filter` action, a clear button or a bare `<input type="search">`. **Read [docs/search_box.md](docs/search_box.md) before changing the controller's timings or the typing carried across the page swap** — the pause values, their rationale and the retuning procedure live there.

- **Markup**: `render 'shared/search_form', url:, hidden:, …` for a list page (a GET form carrying the page's other query parameters, so a search keeps them); `render 'shared/search_box', name:, value:, placeholder:, submit:` for the box alone — `submit: true` only when the box sits in a GET form it should send (the new-repository form's .gitignore filter is inside a POST form: its box only announces its query); `name: nil` for a box that is only read in the browser; `manual: true` for a search too costly to run while typing (code search): it searches on Enter and on clearing only. A dropdown menu or picker panel gets its filter row from `shared/_dropdown_search` (`search:` on `shared/_dropdown`): the row mounts the controller itself, so it travels with the menu when the `dropdown` controller portals it under `<body>`, which drops the targets and actions of any controller outside it.
- **Behavior**: a query is searched once the user pauses — 300 ms after the last keystroke when the results change in place (a picker, a list filtered in the browser), 500 ms when the box sends its form, because that navigates the page and a premature submit cuts a word in two (trimmed; the same query is not searched twice) — and announced on the input as `search-box:search` (`event.detail.query`, bubbles). A box that sends its form keeps the typing going across that navigation: Turbo replaces the page, so the controller copies the text typed while it was loading into the new page's box (`turbo:before-render`) and the connecting box takes the focus and the caret back, searching the newer text once its own pause is over; a link followed meanwhile or a history restoration drops it. Enter searches at once and never submits a surrounding form implicitly; the clear button and Escape in a box with text empty the box, search again and keep the focus; Escape in an empty box is announced as `search-box:escape` (the shared `dropdown` controller closes its menu on it). Page code that empties a box itself dispatches `search-box:reset` (`bubbles: true`) on the input: the box clears without searching. An IME composition is never cut short.
- **Consumers show results only**: a controller that filters or fetches takes `search(event)` and reads `event.detail.query` — `data-action="search-box:search->my-controller#search"` on an ancestor inside the same scope, or a listener wired by hand on the input when the consumer sits outside a portaled menu (`repo_switcher_controller`). It keeps no timer and no `search` target; a fetching consumer drops stale responses (a request counter). `auto-submit` forms ignore the box's `change` event — the box sends its own form.
- Not search boxes (they keep their own code): the @-mention picker (`app/javascript/lib/mention_picker.js`, an autocomplete popover) and CodeMirror's search panel.

---

### 20. List dividers — use the shared theme-aware CSS

Use `app/assets/tailwind/modules/list_dividers.css` for standard list and table separators, including API docs, commits, branches, tags, and LFS files. Both utilities draw the line in `--app-list-divider` (derived from `--app-panel-border` in `tokens.css`) so the line follows the active theme; the hovered / focused row takes `--app-list-divider-highlight`.

- Use `list-dividers` on the list container or `tbody` for separators between direct child rows.
- Use `list-divider` on a row or header that needs a bottom line. For third-party markup such as Swagger UI, apply it with `@apply list-divider` in the feature stylesheet. API docs use it on every operation, including the last one in each group.
- `list-header` (a table header's band, `--app-header-hover-bg`) and `list-surface` (the list's ground) live in the same module.
- Keep the divider width and color in the shared module. Use equal top and bottom padding to center row content between separators.

### 21. Markdown rendering and editing

#### Rendering and layout

Render Markdown through the shared server pipeline. Use `shared/document_prose` for rendered document bodies in knowledge base documents, tickets, and Blob previews. It provides shared prose and themed table styles.

Detail pages must fit the available width without page-level horizontal scrolling. Let long prose wrap and allow flex content columns to shrink. Keep horizontal scrolling inside wide elements such as Markdown tables, code blocks, and diffs.

#### Document titles and editing

Use `shared/document_title` for titles above Markdown content in knowledge base documents, tickets, pull requests, and sprint details. The knowledge base document is the reference. Display at most two lines, place the edit pencil immediately after the visible title, and show the full title in a tooltip when the ellipsis is hovered or focused. The tooltip opens above the ellipsis when space permits and flips below near the top of the pane. Editable titles reuse `ticket-edit`. The input grows from one line to two, then scrolls internally. Enter or clicking outside saves, and Escape cancels. Use the same display component for read-only titles.

Use `shared/markdown_editor` for Markdown editing. Its toolbar, write area, preview, and focus states use the shared theme tokens in `modules/editor.css`. Put the body edit control in its own row at the top of the content card with `shared/markdown_edit_bar`. The row aligns `shared/markdown_edit_action` to the right, with the standard edit pencil and localized **Edit** label. Breadcrumbs are for navigation. Keep the prose selectable and its links clickable.

#### Code blocks and diagrams

Markdown fences and copyable examples share the code-block header, language label, and copy control. Use `shared/code_block` for standalone commands and examples. Pass `code:` for plain text, add `lang:` for Rouge highlighting, or pass `body:` for markup with the shared command, argument, and string classes. The optional `label:` defaults to `bash`. Code samples and the code editor share Breakers-inspired light and Mariana-inspired dark palettes. Mermaid uses the same canvas colors.

Markdown Mermaid rendering uses the shared server pipeline, trusted-layout
Stimulus integration and a locally bundled runtime. Read
[docs/mermaid_rendering.md](docs/mermaid_rendering.md) before changing its
markers, SVG sanitization, Turbo lifecycle or vendored dependencies. Do not
allow user Markdown to set controllers, loosen the HTML sanitizer for SVG,
or introduce runtime CDN dependencies for diagrams.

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

- **Frontend**: Rails 8 Turbo + Stimulus + Tailwind. Layout: `app/views/layouts/application.html.erb`
- **App shell**: pages with a workspace (`.gs-app-shell` — application / repo / profile_settings layouts) never scroll as a document: the body is the viewport, the header keeps its own height and the shell takes the rest, so the icon rail is an in-flow column attached under the header. Only the panes inside (flyout menu, `.gs-workspace-content`, file trees) scroll. Never make the rail `fixed` / `sticky` or give the shell a height computed from the header again.
- **Flyout menu**: in the application and profile_settings layouts the flyout menu (`#gs-flyout-menu`, `shared/namespace_flyout_menu`) is not a column of the layout but a flyout of the icon rail — `flyout_menu_controller` on the shell, the motion in `modules/shell.css` "Flyout menu". With a fine pointer, from 768px up, it is an absolutely positioned card over the content (z-index 29, under the rail's 30, whose tiles the card must never cover; the rail's tooltips are dropped there for every tile — the card names the tile it shows in its title), docked beside the tile whose menu it shows — the one under the pointer, else the page's own — with its title level with the tile, and only as tall as its rows: the controller writes its top as `--gs-flyout-top` (a card whose rows would run past the shell's bottom edge moves up, a taller one scrolls) and places it again on a resize. The rail holds one layout menu per tile (`shared/_flyout_menu_panel`, keyed to its tile by `data-flyout-menu-scope`): every tile's menu is rendered on every page of the namespace, the page's own is in the layout and the others are `hidden` until the pointer rests on their tile — showing a tile's menu is not navigating, the card returns to the page's own menu once the pointer has rested on the rail's blank ground for 250 ms, off the rail it keeps the menu it shows, and only the page's own menu has a selected row. The pointer coming onto the rail opens it after an 80 ms intent delay, the focus reaching the rail or the menu opens it too, it folds 250 ms after the pointer and the focus have both left, Escape folds it, and a menu that was open under the pointer reopens at once after a Turbo visit. The content pane is never a column beside it and never reflows on a hover; without a hover (touch) or below 768px the menu is the in-flow column. The card wears the theme's rail — the rail's ground and the `--app-flyout-menu-*` inks — and its selected row is a frosted-glass tile (`::before`: the rail's selected wash, a lit top edge, a hairline frame — `width: auto`, the sidebars' rule above leaves it 3px wide) with the open tab's color bar on the tile's right edge (`::after`, in the selected ink). The selected rail tile and the menu's selected row draw their highlight on pseudo-elements so it can glide from the item the previous page had selected (`--gs-slide-from`, set by the controller; the previous position travels in sessionStorage, keyed by namespace and by the rail tile the navigation sits under), and the card glides with them (`--gs-card-slide-from`). A tile's navigation is the block of its `render layout: 'shared/flyout_menu_panel'` in `shared/team_flyout_menu` / `shared/user_flyout_menu` — as `nav.flyout-menu-tabs` with `a.flyout-menu-tab.selected-tab` rows from `shared/_flyout_menu_nav`, which carry no color utilities, and a selected row only for the page's own menu — never by mounting its own hover logic.
- **Collapsing header**: in the repo layout `collapsing_header_controller` sits on the body and folds the header — and on the code pages the ref bar — into their rows while a page is read (`body.gs-header-collapsed` in `modules/shell.css`: each bar is pulled away by its own negative margin and the shell grows — never by clipping the header, whose menus are not all portaled; while they fold, the pane's scroll follows its top edge so the content being read stays put). A pane marked `data-collapsing-header-target="scroller"` — the layout's `<main>`, the file list `#main-tree`, the file view's scrollers — collapses it on a downward scroll past 32px; the bars stay folded on any later scroll and return only on a further upward scroll at the pane's top (any wheel tick, ArrowUp / PageUp / Home, a touch pull), on the file view's back-to-top button (`top` target), or on a pane navigating in its frame. A new scrollable pane on a repo page that should drive this takes the `scroller` target; a pane that should not (the file tree) takes nothing.
- **PR reviews**: verdicts are computed from append-only `pr_reviews` rows, never stored; `pr_reviewers` is only the assignment. Never add a stored result or rewrite a review — read [docs/pull_request_reviews.md](docs/pull_request_reviews.md) before changing reviews, the review gate or the `outdate_pr_rereview` toggle.
- **Path history**: an old namespace or repository address is an alias of the same id, never a second row — one `namespace_path_histories` row per namespace rename (`NsPathHistory`), one `repo_path_histories` row per repository path rename (`RepoPathHistory`), written inside the saving transaction (`after_update`, `saved_change_to_*?`); a transfer records nothing and drops the repository's aliases, a destroy deletes the rows. `Repo.find_with_namespace` resolves the namespace first (current path, else alias), then the repository by `namespace_id` (current path, else alias); the Rails route constraints still match current paths only, so old addresses resolve for git, not for pages. An address still owned by someone is refused before the save (`Namespace.path_taken?`, `Repo.exists_same_path_with_namespace?` / `can_update_path_with_namespace?`, the `path_free_of_aliases` validation), never taken over — no `disabled` flags, no cascades, no cache, no job. Read [docs/path_history.md](docs/path_history.md) before changing renames, transfers, `NsPathHistory` / `RepoPathHistory`, `Namespace.find_by_path` / `User.find_by_username` or `Repo.find_with_namespace`.
- **Error pages**: 4xx are rendered by Rails (`render_403` / `render_404`, or `ErrorsController` as `config.exceptions_app` for escaped exceptions, any method, HTML or JSON). 5xx are never rendered by Rails in production: it answers with the bare status and the gateway serves the static pages in `docker/nginx/errors/` (`nginx/prod/error_pages.conf`; `/api/` is never intercepted). Development shows the Rails debug page. Details: [docker/frontend-assets.md](docker/frontend-assets.md#6-error-pages)
- **Own CI**: the root `Jenkinsfile` is Gitskiff's own checks for the optional Jenkins stack (`docker/compose.ci.yml`, `docker/Dockerfile.ci`; [docs/jenkins_ci.md](docs/jenkins_ci.md)). The CI/CD job `ci` that `bin/rails ci:seed` creates triggers it; each stage is one check, reports through the Shared Library into the PR checks tab and the merge gate. Started by hand it runs every check and reports nothing. There is no other CI config (no GitHub Actions / GitLab CI), and the file is owned by CODEOWNERS.
- **No `description_json`** on tickets — Markdown editor only, no JSON rich-text structure
