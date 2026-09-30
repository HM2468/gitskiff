# Gitskiff

Git hosting platform (deep fork of early GitLab open-source), providing repository management, Ticket tracking, Pull Requests, team management, and CI/CD.

**Version**: 5.3.3 | **Main branch**: main

---

## Stack

| Layer | Technology |
|-------|-----------|
| Language | Ruby **4.0.2** (RVM) |
| Go (golang/*) | Go **1.26**+ — minimum for all four projects (gitaly, git-gate, git-hook, git-lfs); docker build uses `golang:1.26-bookworm` |
| Framework | Rails **8.1.3** |
| Database | PostgreSQL 14 |
| Cache / Queue | Redis + Sidekiq + sidekiq-cron |
| Git backend | Gitaly (vendored at `vendor/gems/gitaly`, gRPC) |
| Auth | Devise + Doorkeeper (OAuth2) + JWT + Pundit |
| Serialization | Alba 3.x |
| Frontend | Rails Views + Turbo + Stimulus + Tailwind CSS (Propshaft) |
| Asset JS | Importmap (`config/importmap.rb`) |

**Notable gems**: `ancestry` (tree hierarchy), `aasm` (state machines), `ransack` (search), `kaminari` (pagination), `batch-loader` (N+1 prevention), `enumerize`, `activerecord-import`, `roo` / `caxlsx` (Excel import/export), `commonmarker` + `sanitize` (Markdown), `aws-sdk-s3`, `github-linguist`.

---

## Project Layout

```
app/
  controllers/      # Rails controllers (30 root-level files)
    api/v2/         # REST API v2 controllers (8 files)
    admin/          # Admin-panel controllers
    profiles/       # User profile controllers
  models/           # ActiveRecord models (132 files)
  services/         # Service objects (278 files, recursive)
  jobs/             # Sidekiq jobs (62 files, replaces old workers/)
  serializers/      # Alba serializers (12 files)
  policies/         # Pundit policies (26 files)
  helpers/          # View helpers (ui_icons_helper.rb etc.)
  views/            # ERB templates (frontend rewrite in progress)
  javascript/       # JS entrypoint + Stimulus controllers
    application.js  # Turbo setup, custom confirm dialog
    controllers/    # Stimulus controllers
    events/         # Custom event helpers
  mailers/
  validators/
config/
  routes.rb         # Draws 9 sub-files from config/routes/
  routes/           # admin.rb, api.rb, auth.rb, misc.rb, notification.rb,
                    #   profile.rb, repo.rb, team.rb, user.rb
  settings.yml      # Main app config (top-level key: gitskiff:)
  importmap.rb      # JS package pins (CodeMirror 6, flatpickr, Stimulus, Turbo)
  locales/
    en.yml          # English translations
    zh-CN.yml       # Simplified Chinese translations
db/
  schema.rb         # 76 tables, version: 2026_09_26_000003
  migrate/
  seeds/
    001_repo_tag.rb
    team_roles.rb
    002_ticket_data.rb  # Idempotent seed: priorities / states / field sets / fields
docker/
  compose.yml       # Full production stack
  Dockerfile.rails  # Rails image (includes assets:precompile)
  Dockerfile.golang # Builds gitaly / gitgate / hook
  rails/            # production.rb, puma.rb, entrypoint.sh
  nginx/            # Reverse-proxy + SSH stream config
  golang/           # Go binaries and config
  postgres/         # init.sh
  readme.md         # Docker ops manual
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

Schema version: `2026_09_26_000003` — **76 tables**.

---

## API

| Namespace | Description |
|-----------|-------------|
| `/api/v2/*` | Public REST API (routes: `config/routes/api_v2.rb`) |
| `/api/internal/*` | Internal API for git-gate / git-hook / Gitaly (routes: `config/routes/api_internal.rb`; HMAC, never accepts PATs) |

**Grape API is gone**: all legacy Grape endpoints (`app/api/`, grape gem) fully removed, including the old `doc/api-old/` archive.

### API v2 — implementation rules

- **Scope**: resource content is exposed for read/write — the current user, repos (content, branches, tags, commits, releases), pull requests, tickets, wiki, and team-level resources (knowledge bases, sprints, ...); team members and repo members are exposed read-only (see below). Configuration surfaces are **not** writable: team settings (ticket types / fields / states / priorities / labels are read-only), repo settings and profile settings stay Web-only.
- **Members are read-only**: team members and repo members can only be listed via the API, and every member row must include the member's role (team: the `team_roles` role; repo: `access_level`). Adding / removing / blocking members is **Web UI only** — never expose those as API endpoints.
- **PAT resources**: each new resource family needs a PAT scope — add it to `PersonalAccessToken::RESOURCES` (+ `profiles.access_tokens.resources.*` / `resource_hints.*` locales) before declaring `requires_scope` for it. Team-level resources (knowledge bases, sprints, team members, ...) share one `team` scope (`team:read` / `team:write`); repo members fall under `repo`.
- **Controllers**: `app/controllers/api/v2/**`, inheriting `Api::V2::BaseController` (serializer lookup + `render_resource` / `render_collection` / `render_page`) → `Api::BaseController` (token auth, scopes, errors, pagination headers).
- **Reuse, don't re-implement**: an endpoint must call the same service / policy / scope the Web controller uses (e.g. `Tickets::ListService#user_tickets`, `TeamPolicy::Scope`) and only reshape the response body. If the Web logic is wrong, fix it in the shared service so both sides benefit.
- **Auth**: token only (PAT `gsk_...` via `Authorization: Bearer`, OAuth2, JWT). No cookie sessions, no `?access_token=`.
- **Scopes**: every action must be declared with `requires_scope 'resource:read|write', only: ...` — undeclared actions are denied to PATs. `write` implies `read`.
- **Permissions**: token scope AND the owner's Web permissions. Unreadable resources → `404` (never leak existence); readable but not writable → `403`.
- **Errors**: always `{ error: { code, message, details } }` via `render_error` / `validation_failed` / `not_found` / `forbidden` — never render ad-hoc error JSON. Invalid enum params → `422 validation_failed` (don't silently ignore them).
- **Lists**: plain JSON array + `Link` / `X-Total-Count` / `X-Total-Pages` headers; `page` / `per_page` clamped by `PageSizes` (§10).
- **Serializers**: flat in `app/serializers/`, shared by Web and all API versions (no `app/serializers/api/v2/`). Summary vs detail via Alba traits (`with_traits: :detail`); only a breaking change gets a `V3::XxxSerializer` override (resolved by `serializer_for`). Times are ISO 8601 (`Alba.backend = :active_support`, `config/initializers/alba.rb`).
- Alba 3 auto-detects AR relations/arrays as collections — no `.to_a` needed. Block attributes: `attribute(:x) { |o| o.x }` or `attributes :x` for plain delegation.

### API v2 — OpenAPI document rules

The spec is **hand-written (AI-assisted), spec-and-code in the same change** — no generator gem. Source of truth: `doc/openapi/v2/` (OpenAPI 3.1), bundled at runtime by `OpenapiDocument` (`app/lib/openapi_document.rb`, mtime-cached) and served at `GET /api/v2/openapi.json`; rendered with Swagger UI on the user home "API docs" page.

```
doc/openapi/v2/
  openapi.yaml                 # info, security, tags, shared headers
  components/parameters.yaml   # name => parameter
  components/responses.yaml    # Unauthorized / Forbidden / NotFound / ValidationFailed ...
  components/schemas/*.yaml    # one file per resource area
  paths/*.yaml                 # one file per tag (user, namespaces, repos, pulls, repo_issues, repo_wiki, tickets)
```

- Any API change (route, param, response field, error, scope) **must update the YAML in the same change**.
- Each operation: one `tags` entry (drives the docs mid bar), `x-required-scope` equal to the controller's `requires_scope`, all params with enum / default, and every error the action can return (`$ref` the shared responses).
- Path parameters are declared on **each operation**, never in a path-item-level `parameters:` block (Swagger UI try-it-out leaves those unfilled and sends the raw `{template}`); reusable ones live in `components/parameters.yaml` (`NamespacePath`, `RepoPath`, `PullIid`, `IssueIdent`, `CommentId`, ...).
- `$ref` only document-internal (`#/components/...`); keys must be unique across files (bundling raises on duplicates).
- Schemas describe what the serializer actually emits — derive them from the serializer, not from the model.
- **After editing API routes/controllers or the spec, run** `bin/rails api:docs:check` — it fails on undocumented/unrouted operations, `x-required-scope` mismatches and unresolved `$ref`s. `bin/rails api:docs:bundle` writes the bundled JSON to `tmp/openapi/v2.json`.
- Verify behavior by calling the endpoint (e2e tests below), not just by reading the spec.

### API v2 — e2e tests

- Location: `test/e2e/api/v2/*_test.rb`, one file per tag, each `require_relative 'e2e_helper'` and subclassing `ApiE2E::TestCase`.
- Run: `bin/rails api:e2e` (single file: `TEST=test/e2e/api/v2/namespaces_test.rb bin/rails api:e2e`). Needs a running server. **Never** run `bin/rails test` for these.
- Plain HTTP against `API_E2E_BASE_URL` with the PAT in `API_E2E_TOKEN`, both read from the gitignored `.env`. Never commit a token; `.env.example` holds placeholders only. Rails and the test DB are never loaded; without `API_E2E=1` (set by the rake task) every test is skipped.
- GET-only by default: `post`/`patch`/`put`/`delete` skip unless `API_E2E_ALLOW_WRITE=1`. Write tests must create and clean up their own data.
- Fixtures: `user_path` (token owner, `API_E2E_USER`, default `devuser`) and `team_path` (a team they own with repos / tickets / a PR, `API_E2E_TEAM`, default `openai`), plus `repo_full_path` (`API_E2E_REPO`, default `openai/test-lang-id`: branches / tags / releases / a PR). Don't hardcode other local data (ids, titles, counts) — derive it from earlier responses. Optional fixtures (`API_E2E_OTHER_USER`, `API_E2E_FOREIGN_TEAM`, `API_E2E_EMPTY_REPO`) `skip` when unset.
- Every endpoint test calls `assert_matches_spec(resp, :get, '/path/{template}')`, which validates the body against the served `/api/v2/openapi.json` (json_schemer, `$ref`s resolved), for success and error responses. Also use `assert_status`, `assert_error(resp, status, code)` and `assert_paginated`.
- New or changed endpoints ship with their e2e tests in the same change.

---

## Ticket System — Dynamic Table Design

Ticket is the core **dynamic-schema model**. The `tickets` table holds only universal fields (title/description are field-backed via `cf_title`/`cf_description` + same-named accessors); per-type dynamic fields are defined in `ticket_types` → `fields` and stored in `field_values`.

### Association Chain

```
Ticket (field_set_id)
  └── belongs_to :ticket_type   ← one ticket type definition
        ├── ticket_type (string)     ← "issue" / "bug" / "feature" / "question" / "chore"
        ├── ticket_state_set_id ──→ TicketStateSet → TicketState
        ├── ticket_priority_set_id ──→ TicketPrioritySet → TicketPriority
        └── has_many :ticket_fields         ← dynamic field definitions for this type
              └── has_many :ticket_field_values  ← (ticket_id, field_id) UNIQUE per ticket
```

### Table Reference

| Table | Model | Role |
|-------|-------|------|
| `tickets` | `Ticket` | Universal fields: state_id, priority_id, assignee_id, author_id, team_id, repo_id, field_set_id, ident, iid, parent/root/depth, sort, comment_count, source, deleted_at. title/description live as system fields (cf_title/cf_description) exposed via same-named Ticket accessors |
| `ticket_types` | `TicketType` | One row per ticket type. `ticket_type` string key (e.g. `"issue"`), `is_system=true` rows are protected. Also `TicketType < TicketType` alias exists. |
| `ticket_fields` | `TicketField` | TicketField definitions scoped to a `ticket_field_set_id`. `is_system=true` rows are immutable. `sortable` / `searchable` flags mark fields that support ORDER BY / filtering. |
| `ticket_field_values` | `TicketFieldValue` | One row per (ticket, field). UNIQUE(ticket_id, field_id). Multi-column typed storage: `value_text`, `value_num`, `value_dt`, `value_int`, `value_bool` — each has its own index. |
| `ticket_state_sets` | `TicketStateSet` | State set definitions, 3 presets (Kanban / Scrum / Linear) |
| `ticket_states` | `TicketState` | State rows belonging to a state set |
| `ticket_priority_sets` | `TicketPrioritySet` | Priority set definitions, 3 presets (Severity / P-Level / Urgency) |
| `ticket_priorities` | `TicketPriority` | Priority rows belonging to a priority set |

### Rails Association (canonical form)

```ruby
# Ticket
belongs_to :ticket_type, foreign_key: :field_set_id   # use this name everywhere
has_many   :ticket_field_values

# TicketType
has_many :tickets, foreign_key: :field_set_id
has_many :ticket_fields

# TicketField  (table: ticket_fields)
belongs_to :ticket_type
has_many   :ticket_field_values

# TicketFieldValue  (table: ticket_field_values) — UNIQUE(ticket_id, field_id)
belongs_to :ticket
belongs_to :ticket_field
```

### field_values Write Rule

Dispatch by `fields.value_type`:

| value_type | Column written |
|-----------|----------------|
| `number` | `value_num` (numeric) |
| `date`, `datetime` | `value_dt` |
| `boolean` | `value_bool` |
| `user`, `enum`, `relation` | `value_int` (single option/user id) |
| `multi_enum` | `value_ints` (bigint[], option ids; GIN index, filter with `value_ints && ARRAY[...]`) |
| `text`, `textarea`, `url` | `value_text` |

| field_key | value_type | issue | bug | feature | question | chore | repo_issue |
|-----------|-----------|-------|-----|---------|----------|-------|------------|
| `cf_deadline` | datetime | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `cf_started_at` | datetime | ✓ | ✓ | ✓ | | ✓ | |
| `cf_finished_at` | datetime | ✓ | ✓ | ✓ | | ✓ | |
| `cf_plan_started_at` | datetime | ✓ | | ✓ | | | |
| `cf_story_point` | number | ✓ | | ✓ | | | |
| `cf_branch` | text | | ✓ | | | | ✓ |

`repo_issue` is reserved for repo issues (`RepoIssuesController`, always with a `repo_id`); it is hidden from the team new-ticket form.

Behavior-driven system fields only (deadline drives the overdue scope and
schedule inheritance; started/finished/plan_started drive stats and export;
branch drives PR close linkage on repo tickets). Presentation-only fields
belong to custom fields. Pinned is NOT a field: it will be a ticket↔user
many-to-many association.

### Query Patterns

```ruby
# Read a single field value (single ticket)
ticket.field_value_for('cf_deadline')&.value_dt

# Bulk-load field values for a ticket list (no N+1)
tickets.includes(:ticket_field_values, ticket_type: :ticket_fields)
# then in memory: ticket.field_values.find { |fv| fv.field_id == field.id }

# Sort by a dynamic field (hits idx_fv_dt composite index)
Ticket.joins(<<~SQL).order("fv.value_dt ASC NULLS LAST")
  LEFT JOIN ticket_fields f
    ON f.ticket_field_set_id = tickets.field_set_id
   AND f.field_key = 'cf_deadline'
  LEFT JOIN ticket_field_values fv
    ON fv.ticket_id = tickets.id
   AND fv.field_id = f.id
SQL

# Filter by a boolean dynamic field
Ticket.joins(<<~SQL)
  INNER JOIN ticket_fields f
    ON f.ticket_field_set_id = tickets.field_set_id
   AND f.field_key = 'cf_security_hole'
  INNER JOIN ticket_field_values fv
    ON fv.ticket_id = tickets.id
   AND fv.field_id = f.id
   AND fv.value_bool = true
SQL
```

### System TicketField Protection

`TicketField#before_update` blocks changes to `field_key`, `value_type`, `name_i18n_key`, `is_system`, `ticket_field_set_id` (storage identity must stay stable). System fields and system ticket types are otherwise editable and their field records deletable.
`TicketField` destroy is unrestricted, but `TicketTypes::SettingsService` never deletes the structural `cf_title` / `cf_description` fields.
`TicketType#before_destroy` blocks deletion of any `is_system=true` record (system types: editable, never deletable).

---

## Coding Conventions

### 1. Comments — English only
All code comments (`#`, `//`, `<%#`) must be written in English. Chinese is never allowed in source file comments. This applies to the ENTIRE repository — `app/`, `lib/`, `config/`, `db/`, `golang/` (all Go projects), `docker/`, scripts, Makefiles, and config templates. Documentation files (`*.md`) written for developers must also use English. When writing or editing any comment, always use English regardless of the surrounding context (even when nearby comments or docs are in Chinese).

### 2. Frontend text — i18n required
No hardcoded user-facing strings. Always use `t('key')` / `I18n.t('key')`. Add keys to **both** `config/locales/en.yml` and `config/locales/zh-CN.yml`.

After any change to locale files under `config/locales/`, always run:

```bash
RBENV_VERSION=4.0.2 rbenv exec bundle exec i18n-tasks normalize
```

Also check for gaps and leftovers: `bundle exec i18n-tasks missing` (keys missing in either locale) and `bundle exec i18n-tasks unused` (keys no longer referenced).

### 3. Icons — `remix_icon` helper only
Never hardcode `<i class="ri-*">` in views. Always:
1. Register a semantic key in `app/helpers/ui_icons_helper.rb` → `REMIX_ICONS` hash (e.g. `:ticket`, `:branch`)
2. Use `<%= remix_icon(:key) %>` or `<%= remix_icon(:key, extra_class: '...') %>` in views
3. Extra HTML attrs: `remix_icon(:key, extra_class: '...', data: { foo: 'bar' })`
4. Check for an existing semantically-similar key before adding a new one.

### 4. Migrations — never auto-run
Only generate migration files. The user runs `rails db:migrate` manually. Never run it automatically.

### 5. Alba serializers
- `include Alba::Resource`
- `attributes :x` for simple delegation, `attribute(:x) { |o| o.x }` for computed values
- No `.to_a` on AR relations — Alba 3 handles collections automatically

### 6. Second-confirm dialogs — object in bold italic
Never wrap the operation object in quotes (`"%{name}"` / `「%{name}」`) in confirm messages. Always render it as bold italic:

1. Put the markup in the locale value, and name the key with an `_html` suffix so Rails marks it html-safe and auto-escapes interpolated values:
   ```yaml
   # en.yml / zh-CN.yml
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

### 7. Reuse shared view components — never re-implement
Before writing any form control or common UI element, check `app/views/shared/` and `app/helpers/ui_components_helper.rb` for an existing component. Known components:

| Need | Use |
|------|-----|
| Single date input | `render 'shared/date_picker', name: 'model[field]'` — never a raw `<input type="date">` or manual flatpickr. Locals: `value` ("YYYY-MM-DD"), `placeholder`, `alt_input_class`, `append_to_closest_dialog` (true inside a `<dialog>`) |
| Date range | `render 'shared/date_range_picker', ...` |
| Select dropdown | `ui_select_dropdown name:, options:, selected:` helper |
| User select (single/multiple, searchable, avatar chips) | `render 'shared/user_dropdown_list', input_name:, mode:` + either `users:` (lean `[{id:, name:, avatar_url:}]` array, local filter) or `remote_url:` (JSON endpoint with q/page, infinite scroll). Submits comma-separated user ids |
| Informational banner (system usage notes) | `render 'shared/info_banner', message:, extra_class:` — capped at `max-w-3xl`, sky style |
| Empty state | `render 'shared/empty_state', icon:, title:, description:` |
| Confirm dialog | `shared/second_confirm` partial or `turbo_confirm` (see §6) |
| Avatar | `render 'shared/avatar', subject:, size:, link:` |
| Any button (`<button>`, `button_to`, or a `link_to` styled as a button) | `.btn`/`.btn-{sm,md,lg}`/`.btn-{primary,secondary,danger,danger-outline,ghost,black}` or the `ui_button` / `ui_button_class` helper (`app/helpers/ui_components_helper.rb`). Never hand-roll `border` + `px-*` + `py-*` + `rounded-*` on a button — that's how button heights drift out of sync across pages. `.btn` always reserves a 1px transparent border, so bordered and borderless variants render at the same height. |
| Icon-only square button (copy/edit/delete/download/close triggers) | `.btn-icon` + `.btn-icon-{sm,md,lg}` + `.btn-icon-{ghost,danger,primary-outline}`. Exempt: `wiki-toolbar-btn`, `pagination-btn`, `diff-file-action-btn` — those are intentionally separate systems, don't migrate them to `.btn-icon`. |

### 8. Unified control height — never hardcode heights on inline controls

All single-line controls (buttons, icon buttons, text inputs, selects, dropdown triggers, search boxes) share one height system, defined by three CSS variables in `app/assets/tailwind/application.css` `:root`:

```css
--control-height-sm  /* 26px */
--control-height     /* 30px — md, the default */
--control-height-lg  /* 34px */
```

Classes already wired to these variables: `.btn` (+ `.btn-{sm,md,lg}`), `.btn-icon-{sm,md,lg}`, `.form-input` (single-line only — textarea / `select[multiple]` keep natural height), `.search-box`.

Rules:
- **Never** put `h-8` / `h-9` / `h-10` / `py-*` on any inline control in a view. Height comes from the class (`.btn`, `.form-input`, `.search-box`); adjust size with the `sm`/`md`/`lg` variants only.
- Dropdown trigger buttons must use `form-input` (usually + `form-input-borderless`) or `btn btn-md dropdown-trigger` — never hand-roll `border + px-* + py-*` triggers.
- If a one-off container must match control height and no class fits, use the arbitrary-value utility `h-(--control-height)` — still driven by the same variable.
- Filter/search inputs **inside** dropdown panels (`.dropdown-filter`, user-select panel search) are not inline controls — leave their own sizing alone.
- To retune heights app-wide, change the three variables — nothing else.

### 9. No native browser dialogs — always use in-page `<dialog>` partials

Never use `window.prompt()`, `window.alert()`, or `window.confirm()` in JS. They render unstyled browser chrome (shows "site says…"), can't be styled or i18n-formatted, and break the confirm-dialog conventions in §6. Instead:

- **Confirmations**: `shared/second_confirm` partial or `turbo_confirm` (see §6); for JS-driven dynamic content, render a `<dialog>` partial with a message target the controller fills in.
- **Text input / forms**: render a `<dialog>` partial (modal pattern: `data-controller="modal"` + `dialog#showModal()`, or controller-managed targets) with `.form-input` fields.
- Dialog markup convention: `rounded-xl border border-gray-200 shadow-xl backdrop:bg-black/40`, backdrop click closes (compare `tags/_new_tag_modal.html.erb`, `team_knowledge_bases/_create_dialog.html.erb`).

### 10. Pagination — all sizes come from `PageSizes`, never ad-hoc

Every pagination size in the app is owned by the `PageSizes` module (`app/lib/page_sizes.rb`) — the single source of truth:

| Constant | Value | Use for |
|----------|-------|---------|
| `PAGE_SIZE_XS` | 3 | teaser lists (previews, "recent N" blocks) |
| `PAGE_SIZE_SM` | 5 | compact lists (releases, milestones, heavy rows like diffs) |
| `PAGE_SIZE_MD` | 10 | medium-density lists (events, dashboard feeds) |
| `PAGE_SIZE_ML` | 15 | roomy row lists (team members) |
| `PAGE_SIZE_LG` | 20 | standard tables (tags, branches, wiki history) |
| `PAGE_SIZE_XL` | 50 | large datasets (commits, contributors, search results) |
| `PAGE_SIZE_MAX` | 100 | hard per-page ceiling (API / bulk endpoints) |

Rules:
- **Never** define per-controller/per-service page-size constants (e.g. `PER_PAGE = 10`, `HTML_PER_PAGE = 25`), hardcode `.per(20)` / `.first(15)` for pagination, or hand-roll `params[:page].presence || 1` / `(params[:page] || 1).to_i`.
- `PageSizes` is already included at the base layers — `ApplicationController` and `Service::Base` (`app/services/infra/base.rb`) — so every controller and service uses `PAGE_SIZE_*` directly (no prefix, no extra `include`). Do NOT re-include it in subclasses.
- **Controllers**: read params via the `page_param` / `per_page_param(default:, max:)` helpers, e.g. `per_page_param(default: PAGE_SIZE_MD)`.
- **List services**: `include Pageable` (`app/services/pageable.rb`) and paginate with `.page(page).per(per_page)`; it reads `:page` / `:per_page` from the service params. To use a non-default density, have the controller pass `per_page: per_page_param(default: PAGE_SIZE_MD)` into the service params rather than hardcoding a number in the service.
- **Untrusted per-page values must be clamped**: never feed `params[:per_page]` (or any user-supplied size) directly into `.per(...)` — a huge value becomes a DoS vector. Use `clamp_per_page(raw, default: PAGE_SIZE_*)` (instance method wherever PageSizes is included; `PageSizes.clamp_per_page` for plain classes). It clamps into `[1, PAGE_SIZE_MAX]` and falls back to `default` for absent/invalid input. `Pageable#per_page` and `per_page_param` already do this.
- **No magic numbers in pagination expressions** — the `default:` of `clamp_per_page` / `per_page_param` must be a `PAGE_SIZE_*` constant, never a bare number (`default: 15` ✗, `default: PAGE_SIZE_MD` ✓). Arithmetic like the fetch-one-extra-row has-more probe must keep the constant and the offset visibly separate: `.per(per_page + 1)` with `rows.count > per_page` — never pre-bake the offset into the size (`per = clamp_per_page(...) + 1` ✗).
- To adjust a density app-wide, change it once in `PageSizes` — nothing else.

### 11. Design for long translations — never size UI around Chinese text

Layouts are often eyeballed in Chinese, where labels are 2–4 characters. The same label in English is typically 2–3× wider, and German / Russian can be wider still (e.g. "Sprint planning" / "Планирование спринта" vs 迭代规划). Every UI text slot must survive the longest likely translation:

- **Narrow containers** (mid bar `w-64`, sidebars, dropdown menus, table cells): never place more than **two** text-bearing boxes side by side; put action links, filter cards and nav items **one per row**, full width (icon + label + optional count/chevron).
- **Labels must not silently truncate**: UI labels (buttons, nav items, headings, card titles) wrap (`min-w-0 flex-1 break-words`) rather than `truncate`. Reserve `truncate` for user-supplied data (names, titles, paths) and always add a `title=` tooltip there.
- **Buttons and badges**: no fixed widths (`w-24` etc.) on anything that contains text; let them size to content (`.btn` padding) and allow the row to wrap (`flex-wrap`).
- **Grids of text cards**: only use 3+ columns when the container is wide (main content area); in side panels use `grid-cols-1` or at most `grid-cols-2` with short numeric content.
- When reviewing a layout, mentally substitute the English label and a ~40% longer Russian one; if either would clip or overflow, redesign.

---

## Global Concept Renames (historical, affects all code)

| Old name | New name | Scope |
|----------|----------|-------|
| `enterprise` / `Enterprise` | `team` / `Team` | Tables, models, routes, vars |
| `project` / `Project` | `repo` / `Repo` | Tables, models, routes, vars |
| `issue` / `Issue` | `ticket` / `Ticket` | Tables, models, routes, vars |
| `custom_fields` / `CustomField` | `fields` / `TicketField` | Table, model, services |
| `workers/` | `jobs/` | Directory (Sidekiq jobs) |

> `repository` / `Repository` is **not** renamed — it refers to the Gitaly-layer git object.

---

## Key Config Files

| File | Purpose |
|------|---------|
| `config/settings.yml` | Main app config under `gitskiff:` key; sensitive values from ENV |
| `.env.example` | ENV template — copy to `.env` |
| `config/access_secret_key.yml` | API auth key |
| `config/redis.sidekiq.yml` | Redis connection |
| `config/secrets.yml` | `secret_key_base` |

---

## Local Development

```bash
bundle install
rails db:create && rails db:schema:load
rails runner db/seeds/002_ticket_data.rb   # load ticket system presets
rails s
# separate terminal:
bundle exec sidekiq
```

Sidekiq queues: `post_receive`, `mailer`, `system_hook`, `repo_web_hook`, `common`, `default`

Local dev login for manual UI testing: username `devuser`, password `change-me`.
**Never change any local account's password or credentials** (e.g. via `update_columns(encrypted_password: ...)` or similar) — always reuse the existing credentials above.

---

## Architecture Notes

- **No `finders/`, `contexts/`, `workers/` dirs**: finders/contexts were removed; Sidekiq jobs live in `app/jobs/`
- **No CI config** in the repo currently
- **No `description_json`** on tickets — Markdown editor only, no JSON rich-text structure

---

## MySQL → PostgreSQL — Remaining Issues

These files still contain MySQL-specific syntax; fix on encounter:

| File | Issue |
|------|-------|
| `app/services/csv/team_service.rb:171` | `GROUP_CONCAT` → `STRING_AGG` |
| `app/models/topic.rb` | `IF()` → `CASE WHEN` |
| `app/controllers/admin/operation/complaint/` | `count(IF(...))` → `FILTER (WHERE ...)` |
| `app/services/teams/stats_metric/workload_service.rb` | `IFNULL` → `COALESCE` |
| `app/services/repo_topic_service.rb` | `IF()` → `CASE WHEN` |
| `app/models/team_log.rb` | `REGEXP` → `~` |
| `app/services/doc_nodes/create_service.rb` | `REGEXP` → `~` |
