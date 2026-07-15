# Gitskiff

Git hosting platform (deep fork of early GitLab open-source), providing repository management, Ticket tracking, Pull Requests, team management, and CI/CD.

**Version**: 5.3.3 | **Main branch**: main

---

## Stack

| Layer | Technology |
|-------|-----------|
| Language | Ruby **4.0.2** (RVM) |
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
  schema.rb         # 118 tables, version: 2026_06_08_000007
  migrate/
  seeds/
    001_repo_tag.rb
    team_roles.rb
    ticket_data.rb  # Idempotent seed: priorities / states / categories / fields / refs
docker/
  compose.yml       # Full production stack
  Dockerfile.rails  # Rails image (includes assets:precompile)
  Dockerfile.golang # Builds gitaly / pilot / hook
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

Schema version: `2026_06_08_000007` — **118 tables**.

---

## API

| Namespace | Description |
|-----------|-------------|
| `GET/POST /api/v2/*` | Current REST API (Rails controllers + Alba serializers) |
| `/internal/v1/*` | Gitaly internal API |

Base class: `Api::BaseController < ActionController::API` — JWT/token/OAuth2 auth, Pundit, pagination.

**Current v2 endpoints** (`app/controllers/api/v2/`):
- `GET /api/v2/user` — current user info
- `GET /api/v2/user/teams` — teams (paginated)
- `GET /api/v2/user/repos` — repos (type/visibility/affiliation filters)
- `GET /api/v2/user/tickets` — tickets (with state counts)
- `GET /api/v2/user/pull_requests` — PRs (with state counts)
- `GET /api/v2/user/events` — activity events
- `GET /api/v2/ticket_preset_meta` — ticket category/state/field preset metadata
- `GET /api/v2/ticket_priorities` — priority definitions
- `GET /api/v2/ticket_states` — state definitions

**Grape API is gone**: all legacy Grape endpoints (`app/api/`, grape gem) removed. Archive in `doc/api-old/` — reference only, not runnable.

**Alba rules**:
- Alba 3 auto-detects AR relations/arrays as collections — no `.to_a` needed.
- Block attributes: `attribute(:x) { |o| o.x }` or `attributes :x` for plain delegation.

---

## Ticket System — Dynamic Table Design

Ticket is the core **dynamic-schema model**. The `tickets` table holds only universal fields; per-category fields are stored in `field_values`.

### Table Map

```
tickets
  ├── category_id ──→ ticket_categories
  │                     ├── field_category_refs ──→ fields
  │                     └── category_state_refs ──→ ticket_states
  ├── state_id    ──→ ticket_states
  ├── priority_id ──→ ticket_priorities
  └── (dynamic values) ──→ field_values
                              └── field_id ──→ fields
```

### Table Reference

| Table | Model | Role |
|-------|-------|------|
| `tickets` | `Ticket` | Core table (~22 universal cols: title, state, category, priority, assignee, author, team, repo, ident, iid, parent/root/depth, sort, noteable_count, source, deleted_at) |
| `fields` | `Field` | Field definitions (renamed from `custom_fields`). `is_system=true` rows are immutable; `name_i18n_key` drives i18n display |
| `field_values` | `FieldValue` | One row per (ticket, field). Multi-column typed storage: `value_text`, `value_num`, `value_dt`, `value_int`, `value_bool` — each has its own index |
| `ticket_categories` | `TicketCategory` | 5 system categories: task / bug / feature / question / chore |
| `field_category_refs` | `FieldCategoryRef` | Binds fields to categories. `is_system=true` bindings cannot be deleted |
| `category_state_refs` | `CategoryStateRef` | Defines which states are valid for each category |
| `ticket_states` | `TicketState` | State definitions, 3 presets (Kanban / Scrum / Linear) |
| `ticket_priorities` | `TicketPriority` | Priority definitions, 3 presets (Severity / P-Level / Urgency) |

### field_values Write Rule

Dispatch by `fields.value_type`:

| value_type | Column written |
|-----------|----------------|
| `number` | `value_num` |
| `date`, `datetime` | `value_dt` |
| `boolean` | `value_bool` |
| `user`, `enum`, `relation` | `value_int` |
| `text`, `textarea`, `multi_enum`, `url` | `value_text` |

### 14 System Fields (`fields` table, `is_system=true`)

| id | field_key | value_type | Default categories |
|----|-----------|-----------|-------------------|
| 1 | `cf_deadline` | datetime | task, bug, feature, chore |
| 2 | `cf_started_at` | datetime | task, bug, feature, chore |
| 3 | `cf_finished_at` | datetime | task, bug, feature, chore |
| 4 | `cf_plan_started_at` | datetime | task, feature |
| 5 | `cf_effort_point` | number | task, feature |
| 6 | `cf_weights` | number | task |
| 7 | `cf_branch` | text | bug, feature |
| 8 | `cf_security_hole` | boolean | bug |
| 9 | `cf_milestone` | relation | task, feature |
| 10 | `cf_sprint` | relation | task, feature |
| 11 | `cf_version` | relation | task, bug, feature |
| 12 | `cf_top_level` | boolean | task |
| 13 | `cf_environment` | text | bug |
| 14 | `cf_steps_to_repro` | textarea | bug |

### Query Patterns

```ruby
# Bulk-load field values for a ticket list (no N+1)
fv_map = FieldValue.where(ticket_id: ids).includes(:field).group_by(&:ticket_id)

# Sort by a dynamic field (uses idx_fv_dt index)
Ticket.joins("LEFT JOIN field_values fv ON fv.ticket_id = tickets.id AND fv.field_id = 1")
      .order("fv.value_dt ASC NULLS LAST")
```

### System Field Protection

`Field#before_update` blocks changes to `field_key`, `value_type`, `name_i18n_key`, `is_system`.  
`Field#before_destroy` blocks deletion of any `is_system=true` record.

---

## Coding Conventions

### 1. Comments — English only
All code comments (`#`, `//`, `<%#`) must be written in English. Chinese is never allowed in source file comments. This applies to all files under `app/`, `lib/`, `config/`, and `db/`. When writing or editing any comment, always use English regardless of the surrounding context.

### 2. Frontend text — i18n required
No hardcoded user-facing strings. Always use `t('key')` / `I18n.t('key')`. Add keys to **both** `config/locales/en.yml` and `config/locales/zh-CN.yml`.

After any change to locale files under `config/locales/`, always run:

```bash
RBENV_VERSION=4.0.2 rbenv exec bundle exec i18n-tasks normalize
```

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

---

## Global Concept Renames (historical, affects all code)

| Old name | New name | Scope |
|----------|----------|-------|
| `enterprise` / `Enterprise` | `team` / `Team` | Tables, models, routes, vars |
| `project` / `Project` | `repo` / `Repo` | Tables, models, routes, vars |
| `issue` / `Issue` | `ticket` / `Ticket` | Tables, models, routes, vars |
| `custom_fields` / `CustomField` | `fields` / `Field` | Table, model, services |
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
rails runner db/seeds/ticket_data.rb   # load ticket system presets
rails s
# separate terminal:
bundle exec sidekiq
```

Sidekiq queues: `post_receive`, `mailer`, `system_hook`, `repo_web_hook`, `common`, `default`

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
