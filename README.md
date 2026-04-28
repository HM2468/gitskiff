# Gitskiff


**Pure API backend — no frontend.** All responses are JSON. There are no views, assets, or JavaScript bundles.

---

## Stack

| | |
|---|---|
| Language | Ruby 4.0.2 (RVM) |
| Framework | Rails 8.1.3 |
| Database | PostgreSQL 14 |
| Cache / Queue | Redis + Sidekiq |
| Git backend | Gitaly (vendored at `vendor/gems/gitaly`) |
| Auth | Devise + Doorkeeper (OAuth2) |
| API serialization | Alba 3.x (v2 API) + grape-entity (v3/v4/v5) |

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
| `config/gitskiff.yml` | Main app config (host, mail, Gitaly, etc.) |
| `config/database.yml` | PostgreSQL connection |
| `config/redis.sidekiq.yml` | Redis connection for Sidekiq |
| `config/access_secret_key.yml` | API auth keys |
| `config/secrets.yml` | Rails `secret_key_base` |

---

## API Structure

| Namespace | Description |
|-----------|-------------|
| `/api/v2/*` | Lean REST API — Alba serializers, primary development target |
| `/api/v3/*` | Legacy compatible API — grape-entity |
| `/api/v4/*` | Internal API |
| `/teams/*` | Enterprise API (team_v1) |
| `/internal/v1/*` | Gitaly internal API |

---

## Database

PostgreSQL 14. Schema version: `2026_04_12_000000` (187 tables).

Default connection: `postgres@127.0.0.1:5432`, database `gitskiff_dev`.

### Load schema from scratch

```shell
rails db:create
rails db:schema:load
```

### Import development data (from SQL dump)

```shell
ruby db/mysql_to_pg.rb --import
```

Options:

```
--input  FILE   Input SQL dump (default: db/sample.sql)
--output FILE   Converted PG SQL output (default: db/gitskiff_dev_pg.sql)
--import        Run import after conversion
--db     NAME   Target database (default: gitskiff_dev)
--user   NAME   PostgreSQL user (default: postgres)
--host   HOST   PostgreSQL host (default: 127.0.0.1)
--port   PORT   PostgreSQL port (default: 5432)
```

### Reset and reimport

```shell
psql -U postgres -c "DROP DATABASE IF EXISTS gitskiff_dev; CREATE DATABASE gitskiff_dev;"
rails db:schema:load
ruby db/mysql_to_pg.rb --import
```

---

## i18n

Locale files live in `config/locales/`. The [`i18n-tasks`](https://github.com/glebm/i18n-tasks) gem (development only) helps maintain them.

### Sort locale files alphabetically

```shell
bundle exec i18n-tasks normalize
```

This sorts all keys alphabetically and reformats every locale file in place. Run it after adding or editing translation keys to keep files consistent.

### Find missing translations

```shell
bundle exec i18n-tasks missing
```

Lists keys that exist in one locale but are absent in another.

### Find unused keys

```shell
bundle exec i18n-tasks unused
```

Lists translation keys that are defined in locale files but never referenced in the codebase.

### Check interpolation consistency

```shell
bundle exec i18n-tasks check-consistent-interpolations
```

Reports keys where the set of interpolation variables (e.g. `%{name}`) differs between locales.

---

## Sidekiq Queues

`post_receive`, `mailer`, `system_hook`, `repo_web_hook`, `common`, `default`

---

## Renaming (gitkiff/gitlab → gitskiff)

A migration script handles renaming all `gitkiff`/`gitlab` references to `gitskiff`:

```shell
# Dry run (preview only)
python3 scripts/rename_gitkiff_and_gitlab_to_gitskiff.py

# Apply
python3 scripts/rename_gitkiff_and_gitlab_to_gitskiff.py --apply
```

The script skips `scripts/` and `db/migrate/`, merges `lib/gitlab/` into `lib/gitskiff/`, restores tracked deleted files from git, and creates `config/gitskiff.yml` from the example.

After running, manually update the nested YAML key in `config/gitskiff.yml`:

```yaml
development:
  gitskiff:   # must be "gitskiff", not "gitlab"
    host: ...
```
