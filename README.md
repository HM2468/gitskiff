# GitSkiff

GitSkiff is a self-hosted Git collaboration platform built with Ruby on Rails
and Go. It is being modernized from an early open-source GitLab codebase and
uses GitLab's Gitaly as its repository backend.

The project focuses on repository management, code review and adaptable team
workflows without attempting to reproduce every feature of a full GitLab
installation. It is also an independent engineering project exploring the
modernization of a large legacy Rails application and its integration with Go
services and production-grade Git infrastructure.

**Version**: 5.3.3

## Project Goals

- Provide a practical, self-hosted environment for Git repositories, pull
  requests, tickets, teams, sprints and knowledge sharing.
- Keep product and workflow development in Rails while delegating Git storage
  and data-intensive repository operations to Gitaly.
- Maintain clear service boundaries around Git SSH/HTTP access, authorization,
  server-side hooks and large-file storage.
- Serve as a transparent, inspectable engineering project rather than claiming
  that all underlying Git infrastructure was written from scratch.

GitSkiff is currently under active development. It should not yet be considered
a drop-in replacement for mature forges such as GitLab, Gitea or Gogs.

---

## Architecture

```text
Git clients
   |-- SSH --------------------> git-gate (ssh-gate) --+
   |-- Smart HTTP ------------> git-gate (http-gate) -+--> Gitaly --> repositories
   `-- Git LFS HTTP -----------> LFS service ---------+--> object storage
                                  |
Web/API clients --> Rails application <--> PostgreSQL / Redis / Sidekiq
                         |
                         `--> authorization, policies and collaboration workflows

Git receive-pack --> server-side hooks --> push validation and event delivery
```

The Rails application owns users, teams, authorization and collaboration
workflows. `git-gate` authenticates Git protocol requests and streams repository
operations to Gitaly over gRPC. Server-side hooks enforce GitSkiff push policies
and publish post-receive events for asynchronous processing.

---

## Origins and Attribution

GitSkiff combines original work, substantial adaptations and reused upstream
components. The provenance of these parts is documented explicitly:

| Component | Origin | GitSkiff work |
|---|---|---|
| Rails application | Modernized from an early open-source GitLab codebase | Ruby 4/Rails 8 migration, removal of the legacy Grape APIs, new Rails API v2, Turbo/Stimulus UI rewrite, and continued product development |
| `golang/gitaly` | Reused from [GitLab Gitaly](https://gitlab.com/gitlab-org/gitaly) | GitSkiff module/install integration, configuration and targeted operational customizations |
| `golang/git-gate` | Adapted with reference to [GitLab Shell](https://gitlab.com/gitlab-org/gitlab-shell) and GitLab's Git access flow | Separate SSH and Smart HTTP gateways, GitSkiff authorization integration, Gitaly streaming, LFS authentication and deployment simplification |
| `golang/git-hook` | Inspired by GitLab/Gitaly's server-side hook architecture | GitSkiff-specific push authorization, protected/read-only policies, commit and path validation, large-object checks and Sidekiq event delivery |

GitLab does provide its own server-side hook implementation. In modern GitLab,
Gitaly's `gitaly-hooks` binary is the Git hook entry point for `pre-receive`,
`update`, `post-receive` and `reference-transaction`; it forwards hook execution
to Gitaly's HookService and GitLab's internal authorization flow. GitSkiff's
`golang/git-hook` is a separate implementation for GitSkiff-specific policies
and events—it is not presented as the upstream GitLab hook implementation.

Each upstream component remains subject to its respective license and copyright
notices. See the component directories and repository history for details.

---

## Stack

| Item | Specification |
|---|---|
| Language | Ruby **4.0.2** (RVM) |
| Framework | Rails **8.1.3** |
| Database | PostgreSQL 14 |
| Cache / Queue | Redis + Sidekiq |
| Git backend | GitLab Gitaly (reused in `golang/gitaly`) |
| Git access gateway | Go (`golang/git-gate`), adapted with reference to GitLab Shell |
| Server-side hooks | Go (`golang/git-hook`), inspired by GitLab/Gitaly's hook flow |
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

All legacy Grape API (v2/v3/v4/v5/teams under `app/api/`) has been **fully removed**. The grape gem is gone, and the old `doc/api-old/` archive has also been deleted.

| Namespace | Description |
|-----------|-------------|
| `/api/v2/*` | Current REST API — Rails controllers, Alba 3.x serializers |
| `/internal/v1/*` | Gitaly internal API |

### API v2

Controllers live in `app/controllers/api/v2/`, routes in `config/routes/api_v2.rb`. Everything is organised by namespace (`/api/v2/namespaces/{namespace_path}/...`) plus `/api/v2/user/*` for the token owner. Auth is a personal access token (`Authorization: Bearer gsk_...`).

The hand-written OpenAPI 3.1 spec in `doc/openapi/v2/` is the endpoint reference. It is served at `GET /api/v2/openapi.json` and rendered on the user home "API docs" page.

```bash
bin/rails api:docs:check    # spec vs routes, scopes and $refs
bin/rails api:docs:bundle   # write tmp/openapi/v2.json
```

---

## Testing

| Suite | Location | Command | Needs |
|-------|----------|---------|-------|
| Unit / integration | `test/models`, `test/services`, `test/integration`, `test/mailers` | `bin/rails test` | test database |
| API v2 spec check | `doc/openapi/v2/` | `bin/rails api:docs:check` | nothing |
| API v2 e2e | `test/e2e/api/v2/` | `bin/rails api:e2e` | running server + PAT |
| Notification mail e2e | `test/e2e/mail/` | `bin/rails mail:e2e` | running server + Sidekiq + Mailpit + PAT |

The e2e suites are plain HTTP clients: they never load Rails or the test database. `bin/rails test` picks their files up too, but every e2e test skips itself unless started through its own rake task.

### Unit and integration tests

Run against the test database, so migrate it first when there are pending migrations:

```bash
RAILS_ENV=test bin/rails db:migrate
bin/rails test                                          # all
bin/rails test test/mailers                             # one directory
bin/rails test test/mailers/dispatcher/mailer_test.rb   # one file
bin/rails test test/mailers/dispatcher/mailer_test.rb:12 # the test at a line
bin/rails test -v                                       # per-test names and timing
bin/rails test -n /unsubscribe/                         # tests matching a pattern
```

Notification mail previews (every event template, rendered through the real presenters) are at http://gitskiff.com/rails/mailers in development.

### API v2 e2e tests

`test/e2e/api/v2/*_test.rb` call a **running** server over HTTP and validate every response against `/api/v2/openapi.json`. They don't load Rails and never touch the test database.

1. Create a PAT (Settings → Access tokens) with the read scopes.
2. Put it in `.env` (gitignored). See `.env.example`:
   ```bash
   API_E2E_BASE_URL=http://gitskiff.com
   API_E2E_TOKEN=gsk_...
   API_E2E_USER=devuser        # token owner
   API_E2E_TEAM=openai           # a team they own, with repos / tickets / a PR
   API_E2E_REPO=openai/test-lang-id  # a repo with branches / tags / releases / a PR
   API_E2E_OTHER_USER=           # optional: another user
   API_E2E_FOREIGN_TEAM=         # optional: a team the owner is not in
   API_E2E_EMPTY_REPO=           # optional: a readable repo without commits
   API_E2E_SANDBOX_REPO=         # optional: write-test repo, default <API_E2E_TEAM>/e2e-sandbox
   API_E2E_PERSONAL_SANDBOX_REPO= # optional: personal write-test repo, default <API_E2E_USER>/e2e-sandbox
   ```
3. Run:
   ```bash
   bin/rails api:e2e                                             # all
   TEST=test/e2e/api/v2/users_test.rb bin/rails api:e2e          # one file
   bin/rails api:e2e TESTOPTS=-v                                 # per-test names and timing
   bin/rails api:e2e TESTOPTS="--name=/events/"                  # tests matching a pattern
   API_E2E_ALLOW_WRITE=1 bin/rails api:e2e                       # also run the write tests
   ```

Tests are GET-only. Write calls are skipped unless `API_E2E_ALLOW_WRITE=1` (the token then also needs the write scopes). Issue / wiki write tests run in the sandbox repo, which is created through `POST /namespaces/{namespace_path}/repos` on first use and reused afterwards — the API can't delete repos, so remove it in the Web UI if needed. Don't use `bin/rails test` for these: without `API_E2E=1`, which the rake task sets, they are all skipped.

### Notification mail e2e tests

`test/e2e/mail/*_test.rb` trigger events on a **running** server through API v2, let Sidekiq deliver the mail over SMTP to Mailpit, and read it back through the Mailpit HTTP API. This suite is separate from the API v2 e2e tests (own `MAIL_E2E_*` settings, own rake task) and doesn't load Rails either. What each mail looks like for every event is covered by `test/mailers`; this suite checks real delivery (recipients, actor exclusion, HTML + text parts, links, `List-Unsubscribe` headers, the unsubscribe page).

1. Start the dev stack with `bin/dev`: it runs Mailpit (SMTP `localhost:1025`, UI and API at http://localhost:8025) and Sidekiq. `.env` must point SMTP at it: `SMTP_ADDRESS=localhost`, `SMTP_PORT=1025`, `SMTP_AUTHENTICATION=none`.
2. Put the settings in `.env` (see `.env.example`):
   ```bash
   MAIL_E2E_BASE_URL=http://gitskiff.com
   MAIL_E2E_TOKEN=gsk_...           # PAT with team:write and repo:write
   MAIL_E2E_TEAM=openai             # team the token owner belongs to
   MAIL_E2E_REPO=openai/e2e-sandbox # existing team repo with issues, for comment mails
   MAIL_E2E_RECIPIENT=              # optional: receiving member, default derived from the team's tickets
   MAILPIT_URL=http://localhost:8025
   ```
3. Run:
   ```bash
   bin/rails mail:e2e                                            # all
   TEST=test/e2e/mail/notification_mails_test.rb bin/rails mail:e2e  # one file
   bin/rails mail:e2e TESTOPTS=-v                                # per-test names and timing
   bin/rails mail:e2e TESTOPTS="--name=/assigned/"               # tests matching a pattern
   MAIL_E2E_KEEP=1 bin/rails mail:e2e                            # keep the mail in Mailpit to inspect it
   MAIL_E2E_TIMEOUT=40 bin/rails mail:e2e                        # wait longer for delivery (default 20s)
   ```

The actor never gets mail about their own action, so mail goes to another team member, who needs a primary email and email notifications switched on. The tests always write: each one creates `e2e-mail-` tickets / issues and deletes them again, along with the Mailpit messages it read. The unsubscribe test only GETs the confirmation page, because a POST would really unsubscribe the recipient. PR and team-member mails can't be triggered this way (the API is read-only there).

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
