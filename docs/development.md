# Local Development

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

Docker is needed for the MinIO, Mailpit and nginx processes started by `bin/dev`.

## Setup

```shell
rvm install 4.0.2 && rvm use 4.0.2
bundle install

cp .env.example .env                                              # then fill in local paths and secrets
cp config/environments/development.rb.example config/environments/development.rb

bin/rails db:create db:schema:load
bin/rails runner db/seeds/002_ticket_data.rb                       # ticket system presets
```

## Run

```shell
bin/dev
```

`bin/dev` starts everything in `Procfile.dev` with foreman: Rails, Tailwind watcher, Sidekiq, Gitaly, the git gates, the LFS server, MinIO, Mailpit (dev mail UI at http://localhost:8025) and nginx. If one process exits, foreman stops all of them — restart `bin/dev`.

Sidekiq queues: `post_receive`, `mailer`, `system_hook`, `repo_web_hook`, `common`, `default`.

## Configuration files

| File | Purpose |
|------|---------|
| `.env` (from `.env.example`) | All environment-specific values: database, Redis, host, SMTP, MinIO, Gitaly, e2e settings |
| `config/settings.yml` | Main app config under `gitskiff:`; sensitive values are read from ENV |
| `config/database.yml` | PostgreSQL connection (env-driven) |
| `config/access_secret_key.yml` | API auth keys |
| `config/secrets.yml` | Rails `secret_key_base` |
| `config/environments/*.rb` (from `*.rb.example`) | Per-environment Rails config, gitignored |

## Frontend

Rails 8 Turbo + Stimulus + Tailwind CSS (Propshaft, Importmap).

| Path | Purpose |
|------|---------|
| `app/views/` | ERB templates |
| `app/javascript/application.js` | JS entrypoint |
| `app/javascript/controllers/` | Stimulus controllers |
| `config/importmap.rb` | Importmap pins |
| `vendor/javascript/` | Vendored JS libraries |


## Permissions

Controllers and the API use [Pundit](https://github.com/varvet/pundit) policies (`app/policies/`). See also [repo-permissions.md](repo-permissions.md).
