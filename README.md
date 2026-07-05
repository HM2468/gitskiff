# Gitskiff

A Git hosting platform deeply customized from an early open-source GitLab base, providing repository management, ticket tracking, pull requests, team management, knowledge base and full DevOps functionality.

**Version**: 5.3.3

---

## Stack

| Item | Specification |
|---|---|
| Language | Ruby **4.0.2** (RVM) |
| Framework | Rails **8.1.3** |
| Database | PostgreSQL 14 |
| Cache / Queue | Redis + Sidekiq |
| Git backend | Gitaly (vendored at `vendor/gems/gitaly`) |
| Auth | Devise + Doorkeeper (OAuth2) |
| API serialization | Alba 3.x (v2 API) |
| Frontend | Rails Views + Turbo + Stimulus (rewrite in progress) |

---

## Prerequisites

### macOS

```shell
brew install gcc cmake zstd openssl postgresql@14 libsodium re2 icu4c shared-mime-info
```

### Ubuntu 22.04

```shell
apt-get install -y --no-install-recommends \
  build-essential libjemalloc-dev libre2-dev cmake \
  libsodium-dev libpq-dev libssl-dev libvips-dev \
  python3-docutils procps logrotate
```

---

## Local Development Setup

### 1. Install Ruby

```shell
rvm install 4.0.2
rvm use 4.0.2
```

### 2. Install gems

```shell
bundle install
```

### 3. Configure

```shell
cp config/gitskiff.yml.example config/gitskiff.yml
cp config/redis.sidekiq.yml.example config/redis.sidekiq.yml
```

Edit `config/gitskiff.yml` as needed (host, Gitaly socket path, etc.).

### 4. Set up the database

```shell
rails db:create
rails db:schema:load
```

### 5. Start the server

```shell
rails s
```

### 6. Start Sidekiq (separate terminal)

```shell
RAILS_ENV=development bundle exec rake sidekiq:start
```

---

## Configuration Files

| File | Purpose |
|------|---------|
| `config/settings.yml` | Main app config (host, mail, Gitaly, etc.; sensitive values injected via ENV) |
| `config/gitskiff.yml` | Gitskiff-specific config (host, protocol, gitignore path, etc.) |
| `.env.example` | Environment variable template — copy to `.env` and fill in local values |
| `config/database.yml` | PostgreSQL connection |
| `config/redis.sidekiq.yml` | Redis connection for Sidekiq |
| `config/access_secret_key.yml` | API auth keys |
| `config/secrets.yml` | Rails `secret_key_base` |

---

## API Structure

All legacy Grape API (v2/v3/v4/v5/teams under `app/api/`) has been **fully removed**. The grape gem is gone. Old implementations are archived in `doc/api-old/` for business logic reference only — they are not runnable.

| Namespace | Description |
|-----------|-------------|
| `/api/v2/*` | Current REST API — Rails controllers, Alba 3.x serializers |
| `/internal/v1/*` | Gitaly internal API |

### Current v2 endpoints (`app/controllers/api/v2/`)

| Endpoint | Description |
|----------|-------------|
| `GET /api/v2/user` | Current user info |
| `GET /api/v2/user/teams` | Teams the user belongs to (paginated) |
| `GET /api/v2/user/repos` | User repositories (filterable by type/visibility/affiliation) |
| `GET /api/v2/user/tickets` | User tickets (with status counts) |
| `GET /api/v2/user/pull_requests` | User pull requests (with status counts) |
| `GET /api/v2/user/events` | User activity events |

---

## Database

PostgreSQL 14. Schema version: `2026_04_12_000000` (187 tables).

Default connection: `postgres@127.0.0.1:5432`, database `gitskiff_dev`.

```shell
rails db:create
rails db:schema:load
```

---

## Frontend

The frontend is being **fully rewritten** using Rails 8 Turbo + Stimulus. The old frontend has been deleted.

| Path | Purpose |
|------|---------|
| `app/views/` | ERB templates |
| `app/javascript/application.js` | JS entrypoint (Importmap) |
| `config/importmap.rb` | Importmap pin configuration |
| `vendor/javascript/` | Vendored JS libraries |


---

## Coding Conventions

### Comments

All code comments (`#`, `//`, `<%# %>`) must be written in **English**. No Chinese comments.

### i18n

All user-facing text in views (buttons, labels, hints, error messages) must use `t('...')` / `I18n.t('...')`. Never hardcode display strings. Keep both `config/locales/en.yml` and `config/locales/zh-CN.yml` in sync.

```shell
# Sort locale files after editing
bundle exec i18n-tasks normalize

# Find missing translations
bundle exec i18n-tasks missing

# Find unused keys
bundle exec i18n-tasks unused
```

### Icons

All icons must go through the `remix_icon` helper — **never** write `<i class="ri-*">` directly in views.

**Step 1** — register a semantic key in `app/helpers/ui_icons_helper.rb`:

```ruby
REMIX_ICONS = {
  repo:   'ri-git-repository-line',
  branch: 'ri-git-branch-line',
  close:  'ri-close-line',
  # ...
}.freeze
```

**Step 2** — use in views:

```erb
<%= remix_icon(:repo) %>
<%= remix_icon(:branch, extra_class: 'text-gray-500 flex-shrink-0') %>
<%= remix_icon(:check, extra_class: 'text-sm', data: { target: 'checkIcon' }) %>
```

Before adding a new key, check whether a semantically similar key already exists.

---

## Sidekiq Queues

`post_receive`, `mailer`, `system_hook`, `repo_web_hook`, `common`, `default`

---

## Permissions

Controllers and API use [Pundit](https://github.com/varvet/pundit) policies (`app/policies/`).

