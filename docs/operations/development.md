# Local Development

This is the native `bin/dev` workflow: Rails, Sidekiq and the Tailwind watcher run on the host, the Go services (Gitaly, the git gateways, lfsd, MCP) in their production images, so the stack exercises the same Linux binaries and entrypoints as a deployment. To start **all services in containers** without installing Ruby, PostgreSQL or Redis locally, use
[Docker development](docker_development.md) instead. The two modes have
separate data/settings and must not run on the same host ports simultaneously.

This guide rebuilds a complete development environment from a fresh clone: web, git over HTTP / SSH, LFS, mail, webhooks and the MCP server, served at `http://gitskiff.test` by default. HTTPS is optional for clients such as Claude Code that require it for MCP OAuth ([Local HTTPS](#local-https)).

Secrets are never written here. Each one names its source: a generator command, a committed dev default, or "pick any value".

## Overview and rules

There are two independent local workflows: `bin/dev` ([docs/operations/development.md](development.md)) and the complete Docker stack (`docker/build-dev.sh`, `docker/compose.sh dev up -d`; [docs/operations/docker_development.md](docker_development.md)). `bin/dev` runs Rails, Sidekiq and the Tailwind watch natively and the Go services — Gitaly, the git gates, lfsd, MCP — in their production images (`gitskiff/<service>:dev`, built by hand with `bin/dev-go build`, the same Linux binaries and entrypoints as a deployment; macOS builds differ in GNU vs BSD tools and are no longer what `bin/dev` runs). The Docker stack starts every service in containers. Only `bin/test` still runs natively built Go binaries (`golang/build-all.sh`). Customer deployments use `docker/compose.sh prod` with external infrastructure by default. Never start either stack to validate changes automatically: existing container entrypoints run migrations. Use `config` validation or the standalone Compose configuration tests instead.

The local default URL is `http://gitskiff.test` (hosts entry, no certificate required); HTTPS with mkcert is optional for Claude MCP testing. `gitskiff.com` is the project demo domain. Customer deployments configure their own canonical domain; see [docs/operations/deployment.md](deployment.md#customer-domains-and-the-demo-environment). Read [docs/operations/development.md](development.md) for matching Rails/ActionCable, optional nginx TLS, Git/LFS, and MCP configuration. Do not hardcode the demo domain for customer deployments or replace deployed URLs/product email identities when editing local host settings.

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

Local dev login for manual UI testing: the seeded accounts in [docs/operations/development.md](development.md), or a personal account recorded in the git-ignored `CLAUDE.local.md`.
**Never change any local account's password or credentials** (e.g. via `update_columns(encrypted_password: ...)` or similar) — always reuse the existing credentials.

## Which mode to use

| Mode                | Command                                                                                                           | Use it for                                                                                 | Guide                                                                        |
| ------------------- | ----------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------- |
| Native development  | `bin/dev`                                                                                                         | Day-to-day coding with reloading (Rails native, Go services in their production images)  | this page                                                                    |
| Container dev stack | `docker/compose.sh dev up -d`                                                                                     | Running every service in containers without local toolchains; checking the packaged images | [docker_development.md](docker_development.md)                               |
| Local test run      | `bin/test`                                                                                                        | All unit + integration tests on a rebuilt `gitskiff_test`                                  | [Testing](#testing)                                                          |
| Optional Jenkins CI | `docker/compose.sh ci up -d` (next to `bin/dev`) or `docker/compose.sh dev --ci up -d` (with the container stack) | Running the checks in an isolated Jenkins; CI/CD integration work                          | [Optional: Jenkins CI](#optional-jenkins-ci), [jenkins_ci.md](jenkins_ci.md) |
| Customer deployment | `docker/compose.sh prod up -d`                                                                                    | Production; no Jenkins, no bundled infrastructure by default                               | [deployment.md](deployment.md)                                               |

Run only one of `bin/dev` and the container dev stack at a time. The Jenkins stack is never started by either; it only runs when you start it.

## Quick start

Once the one-time setup below is done, day-to-day development is three commands:

```shell
bundle install        # after pulling gem changes
bin/dev-go build      # after pulling Go changes; builds the four :dev images
bin/rails db:migrate  # after pulling migrations
bin/dev               # starts everything; open http://gitskiff.test
```

`bin/dev` (foreman) starts the whole stack — Rails, Sidekiq and the Tailwind watcher natively; Gitaly, the Go gateways, LFS, MCP, MinIO, Mailpit and the dev nginx as containers — and re-renders every service config from the `.tmpl` templates on each start (the Go ones inside their image entrypoints). It does **not** build anything: the Go images `gitskiff/<service>:dev` must be built first with `bin/dev-go build` ([Go services](#5-go-services)) and rebuilt after pulling Go changes, the same way `bundle install` covers the Ruby side; `bin/dev` refuses to start while one is missing. Only `bin/test` still runs natively built Go binaries ([Testing](#testing)). Production deployment (Docker) is a separate flow: [deployment.md](deployment.md).

## Prerequisites

### macOS

```shell
brew install gcc cmake zstd openssl postgresql@18 redis libsodium re2 icu4c shared-mime-info gettext go
brew services start postgresql@18
brew services start redis
```

- `gcc`, `cmake`, `zstd` and `go` are only needed by `bin/test`, whose integration stack runs the natively built Go binaries; `bin/dev` runs the Go services from images and needs none of them.
- `gettext` provides `envsubst`, which renders the gitaly config of the test stack (`Procfile.test`) and of `bin/render-dev-configs`.
- `go` must be 1.26+.
- `mkcert` is only needed for optional [Local HTTPS](#local-https).

### Ubuntu 22.04

Enable the [PostgreSQL Apt repository](https://www.postgresql.org/download/linux/ubuntu/)
first; Ubuntu 22.04's default repository does not provide PostgreSQL 18.

```shell
apt-get install -y --no-install-recommends \
  build-essential libjemalloc-dev libre2-dev cmake \
  libsodium-dev libpq-dev libssl-dev libvips-dev \
  python3-docutils procps logrotate gettext-base \
  postgresql-18 redis-server
```

Install Go 1.26+ from https://go.dev/dl/. Only install mkcert if you opt in to [Local HTTPS](#local-https).

### Both

- **Ruby 4.0.10** through rbenv (`.ruby-version` pins it): `rbenv install 4.0.10`.
- **git-lfs 3.0+** (`brew install git-lfs` / `apt-get install git-lfs`): LFS over SSH uses only the pure-SSH `git-lfs-transfer` protocol.
- **Docker**: OrbStack or Docker Desktop on macOS. It runs the Go services of `bin/dev` (Gitaly, the git gateways, lfsd, MCP — from the images `bin/dev-go build` makes) as well as its MinIO, Mailpit and nginx processes.
- **Host ports** that must be free: 80, 443, 22 and 2222 (nginx; 443 is reserved for optional HTTPS and has no listener by default), 3000–3002, 3005 and 3356 (Rails and the Go services), 9000/9001 (MinIO), 1025/8025 (Mailpit), 9999 (Gitaly).
  - Port 22 clashes with macOS Remote Login (sshd). Either turn Remote Login off, or use port 2222 only and drop `-p 22:22` from `Procfile.dev`.

## Setup

### 1. Gems

```shell
bundle install
```

### 2. Config files

Copy these gitignored templates. They are per machine and never committed:

```shell
cp .env.example.dev .env
cp config/environments/development.rb.example config/environments/development.rb
```

| File                                                   | Committed? | Notes                                                                                                                                                             |
| ------------------------------------------------------ | ---------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `.env` (from `.env.example.dev`)                       | no         | Every machine-specific value and secret, see [step 3](#3-fill-in-env)                                                                                             |
| `config/environments/development.rb` (from `.example`) | no         | Use it as is. It already allows `gitskiff.test` and its ActionCable origin ([below](#4-configenvironmentsdevelopmentrb))                                          |
| `config/environments/test.rb`                          | yes        | Committed — the test environment is shared infrastructure (the integration suites depend on its gitaly storage branch and `redis_cratos`), not per-machine config |
| `config/database.yml`                                  | yes        | Reads `DB_*` from `.env`                                                                                                                                          |
| `config/settings.yml`                                  | yes        | Main app config under `gitskiff:`. Secrets come from ENV                                                                                                          |

`bin/dev` loads `.env` through foreman. A plain `bin/rails …` loads it through dotenv. Restart `bin/dev` after editing `.env`.

### 3. Fill in `.env`

`.env.example.dev` documents every variable inline. What each group needs:

| Group             | Variables                                                                                           | What to set                                                                                                                                                                                                                                                                                                   |
| ----------------- | --------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Database          | `DB_HOST`, `DB_PORT`, `DB_USERNAME`, `DB_PASSWORD`, `DB_NAME`, `DB_NAME_TEST`                       | Your local PostgreSQL role. A Homebrew install's superuser is usually your macOS username with an empty password. `DB_PASSWORD` is also rendered into `gitaly.toml`                                                                                                                                           |
| Redis             | `REDIS_URL`                                                                                         | `redis://localhost:6379`. Rails, Sidekiq, the post-receive hook, lfsd and the MCP server share it; `bin/dev-go` hands its port and password to the lfsd and mcp containers, which dial the host through `host.docker.internal`                                                                              |
| Puma              | `PORT`, `WEB_CONCURRENCY`, `RAILS_MAX_THREADS`, `PIDFILE`, `PUMA_STATE`                             | Keep the defaults                                                                                                                                                                                                                                                                                             |
| Paths             | `GITSKIFF_REPOS_PATH`                                                                               | An absolute directory, e.g. `~/work/data/repositories` written out in full: Rails builds repository paths from it, the gates strip it, and `bin/dev-go` mounts it into the gitaly container at that same path                                                                                                 |
|                   | `MINIO_DATA_PATH`                                                                                   | Any absolute directory, the MinIO data volume                                                                                                                                                                                                                                                                 |
|                   | `GITALY_BIN_DIR`                                                                                    | `bin/test` only (its native gitaly): `<repo>/golang/gitaly/_build/bin`                                                                                                                                                                                                                                       |
|                   | `GITALY_LOG_DIR`                                                                                    | `<repo>/golang/gitaly/logs`; mounted into the gitaly container, the git-hook logs landing under `hooks/`                                                                                                                                                                                                      |
|                   | `GITALY_GIT_BIN_PATH`                                                                               | `bin/test` only: output of `which git`                                                                                                                                                                                                                                                                        |
| Host              | `GITSKIFF_HOST`, `GITSKIFF_PROTOCOL`                                                                | `gitskiff.test` and `http` (default, no certificate needed), see [Local hostname](#local-hostname-gitskifftest). `GITSKIFF_HOST` takes an optional `:port` suffix; `GITSKIFF_PROTOCOL` must be `http` or `https` (boot fails on anything else). For Claude MCP testing, opt in to [Local HTTPS](#local-https) |
| Gitaly            | `GITALY_STORAGE_NAME`, `GITSKIFF_RAILS_URL`                                                           | Keep the defaults (`gitaly-1`, `http://localhost:3000`): `bin/dev-go` uses the storage name as the gitaly container's network alias, while the Rails URL is only for natively built binaries — the Go containers call Rails through the dev nginx as `http://<GITSKIFF_HOST>` (development Rails admits that host name only) |
| Internal secret   | `GITSKIFF_INTERNAL_TOKEN`                                                                           | Any random string, e.g. `openssl rand -hex 32`. Rails, Gitaly, both gates, the hooks, lfsd and MCP all read it from `.env` (the Go containers through `bin/dev-go`): the templates are re-rendered on every `bin/dev` start, so there is nothing to copy around. A stale rendered config shows up as 401s from `/api/v1/internal/*` |
| LFS               | `GITSKIFF_LFS_URL`                                                                                  | `http://127.0.0.1:3356`                                                                                                                                                                                                                                                                                       |
| SMTP              | `SMTP_*`                                                                                            | Keep the defaults: `localhost:1025`, which is Mailpit, no auth                                                                                                                                                                                                                                                |
| MinIO             | `MINIO_ENDPOINT`, `MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY`, `MINIO_REGION`                            | Keep the defaults. `minioadmin` / `minioadmin` matches the root user that `Procfile.dev` starts MinIO with. Rails uses the endpoint as is; `bin/dev-go` gives the lfsd container `http://<GITSKIFF_HOST>:<port of MINIO_ENDPOINT>` instead, which git clients must reach too (presigned LFS URLs)                           |
| Record encryption | `ACTIVE_RECORD_ENCRYPTION_*`                                                                        | **Required for webhooks**: `WebHook` encrypts `url`, `auth_secret` and `custom_headers`. Generate with `bin/rails db:encryption:init` and paste the three values. Don't change them later, or existing webhooks can't be decrypted                                                                            |
| Auto-generated    | `SECRET_KEY_BASE`, `GITSKIFF_INTERNAL_TOKEN`, `ACTIVE_RECORD_ENCRYPTION_*`, `SSH_GATE_STATUS_TOKEN` | Optional: any left unset in `.env` are filled by `bin/gen-secrets` from stable files under `tmp/secrets/` — the `bin/dev` / `bin/test` counterpart of `docker/secrets/init.sh`. Delete `tmp/secrets/` only if you accept invalidating whatever those keys signed or encrypted                                 |

### 4. Local directories

```shell
source .env   # or substitute the paths by hand
mkdir -p "$GITSKIFF_REPOS_PATH" "$MINIO_DATA_PATH" "$GITALY_LOG_DIR"
```

### 5. Go services

`bin/dev` runs the Go services — gitaly (with the git hooks), http-gate and ssh-gate (one container, as in a deployment), lfsd and mcp — from their production images, built from `docker/Dockerfile.gitaly` and `docker/Dockerfile.golang`: the same images `docker/compose.sh dev` uses, so the development stack exercises the same Linux binaries, entrypoints and config templates as a deployment instead of macOS builds (GNU and BSD tools differ — `du` for one — and every difference would otherwise need a platform fork in the Go sources). Build the four images once, and again after pulling Go changes:

```shell
bin/dev-go build              # gitaly, git-gate, lfsd, mcp: the docker/build-dev.sh bake invocation
bin/dev-go build gitaly mcp   # a subset
bin/dev-go check              # what bin/dev runs before foreman: all four :dev images present?
```

- Images are built **by hand only** — nothing compares sources to images. After editing anything under `golang/` or `docker/{gitaly,git-gate,lfsd,mcp}/`, run `bin/dev-go build <service>` and restart `bin/dev`; `bin/dev` refuses to start while an image is missing and names the command to run.
- Each `bin/dev` start recreates the four containers (`gitskiff-dev-gitaly`, `gitskiff-dev-git-gate`, `gitskiff-dev-lfsd`, `gitskiff-dev-mcp`, on the `gitskiff-dev` network), so a rebuilt image or a changed `.env` always takes effect and no `docker rm` is ever needed.
- The image entrypoints render the service configs from the production templates in `docker/{gitaly,git-gate,lfsd,mcp}/` on every start, with the development values `bin/dev-go` passes as environment. The host repositories directory (`GITSKIFF_REPOS_PATH`) is mounted into the gitaly container at its own path, so Rails, the gates and gitaly agree on every repository path without translation; the containers reach PostgreSQL, Redis and MinIO on the host through `host.docker.internal`, the Rails internal API through the dev nginx as `http://gitskiff.test` (development Rails admits that host name only — `config.hosts` — so a direct `host.docker.internal:3000` would be blocked), and each other by name (`gitaly-1`, `lfsd`) on the `gitskiff-dev` network, exactly as under compose.
- The first gitaly build takes minutes (libgit2 via cmake + cgo). Apple Silicon builds `linux/arm64`, already a GNU userland; `DOCKER_DEFAULT_PLATFORM=linux/amd64` matches production's architecture but runs under emulation.
- **`bin/test` still runs natively built binaries** ([Testing](#testing)): build them with `golang/build-all.sh` (toolchain / proxy preflight included; per component, `make` in `golang/gitaly`, `make build` in `golang/git-gate`, `golang/git-lfs`, `golang/mcp`, and `make build && make hookd PREFIX=_build && mkdir -p _build/logs _build/config` in `golang/git-hook`, which fetches and builds libgit2 on first build). `bin/render-dev-configs` renders the configs of such a native tree for running a Go service by hand outside both stacks; the test stack renders its own (`bin/render-integration-*`).

### 6. Host machine

Add the hostnames to `/etc/hosts` (details in [Local hostname](#1-host-machine-etchosts)):

```
127.0.0.1       gitskiff.test
127.0.0.1       gitaly-1
```

### 7. Optional HTTPS

Skip this step for normal development: `bin/dev` defaults to HTTP and needs
no certificate. `docker/nginx/dev/tls.conf.example` is inactive until copied
to the gitignored `tls.conf`. For Claude MCP testing, follow
[Local HTTPS](#local-https).

### 8. Database and seed data

```shell
bin/rails db:create db:schema:load
bin/rails db:seed
```

`db:seed` loads every file in `db/seeds/` in order. All of them are idempotent:

| Seed                 | Creates                                                                                                                                                                                                                                      |
| -------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `001_admin_user.rb`  | The super-admin account, unless one exists: `demo-admin` / `admin@gitskiff.com`, overridable with `ADMIN_USERNAME` / `ADMIN_EMAIL`. Initial password `gitskiff123` (`User::INITIAL_PASSWORD`), which must be changed at the first sign-in |
| `002_ticket_data.rb` | Ticket presets: priorities, states, types, fields                                                                                                                                                                                            |
| `003_team_roles.rb`  | The six shared system team roles (owner, manager, maintainer, developer, member, contractor)                                                                                                                                                |

**Demo data** (`db/seeds/demo/`, not loaded by `db:seed`): a _Demo Team_ owned
by `demo-alice`, six members covering every team role (`demo-alice` owner /
`demo-bob` manager / `demo-eve` maintainer / `demo-carol` developer /
`demo-dave` member / `demo-jenkins` contractor, initial password
`gitskiff123`, changed at the first sign-in), _Demo sprint_ with one ticket
per type and a few knowledge-base documents in folders. The content explains
the features it uses and is ordinary data, small enough to edit or delete.
Nothing it creates publishes events or sends notifications.

- New databases get it once: `db:migrate` ends with `seeder:install`
  (`lib/tasks/seeder/install.rake`), which also loads the seeds above. A
  marker in `ar_internal_metadata` keeps it from running again; databases
  that already have a team are only marked. Not hooked in the test
  environment, and `db:schema:load` alone never runs it.
- The knowledge-base documents are database-backed (PostgreSQL, see
  [knowledge_base_storage.md](../design/knowledge_base_storage.md)), but they are written
  in the same step as the demo avatars (MinIO) and the empty demo repository
  (Gitaly), which need the app server, Gitaly and MinIO running — so the whole
  step is left pending and run by a background thread once Puma boots
  (`Seeder::DemoKnowledgeBase`, Puma `after_booted`), retrying until they are
  up. No Sidekiq needed.
- By hand: `bin/rails seeder:demo` (idempotent; needs the seeds above); its
  documents, avatars and repository follow on the next app start, or right
  away with `bin/rails seeder:demo_kb` while `bin/dev` runs.

### 9. First start

```shell
bin/dev
bin/rails setup:minio     # once, in a second terminal while bin/dev runs: creates the MinIO buckets and their policies
```

Open http://gitskiff.test and sign in as `demo-admin` (password `gitskiff123`, changed at the first sign-in), or register your own user.

Next steps you can take from the UI:

- add an SSH key to push over SSH;
- create a personal access token (Settings → Access tokens) for HTTP git and the API.

## Run

```shell
bin/dev
```

`bin/dev` checks that the four Go `:dev` images exist (`bin/dev-go check`), installs foreman if it is missing, then starts everything in `Procfile.dev`:

| Process    | Port                                           | What                                                                                                                      |
| ---------- | ---------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| `web`      | 3000                                           | Rails (puma), bound to `0.0.0.0`                                                                                          |
| `css`      | –                                              | Tailwind watcher                                                                                                          |
| `worker`   | –                                              | Sidekiq. Queues: `post_receive`, `mailer`, `system_hook`, `repo_web_hook`, `common`, `default`                            |
| `gitaly`   | 9999                                           | Git storage (gRPC): container `gitskiff-dev-gitaly` (`gitskiff/gitaly:dev`); its entrypoint renders the config and the hook configs. Network alias `gitaly-1`, how the gates dial it |
| `git-gate` | 3001 → container 8806, 3002 → container 2222   | Git smart HTTP and git SSH: one container `gitskiff-dev-git-gate` (`gitskiff/git-gate:dev`), both gates as in a deployment |
| `lfs`      | 3356                                           | LFS server: container `gitskiff-dev-lfsd` (`gitskiff/lfsd:dev`); network alias `lfsd`, where http-gate signs LFS requests on to |
| `mcp`      | 3005                                           | MCP server for AI agents: container `gitskiff-dev-mcp` (`gitskiff/mcp:dev`)                                               |
| `minio`    | 9000, console 127.0.0.1:9001                   | Object storage (LFS, attachments, avatars). Console login `minioadmin` / `minioadmin`                                     |
| `mailpit`  | 127.0.0.1:1025 SMTP, http://localhost:8025 UI  | Catches every dev mail. Kept in memory only                                                                               |
| `nginx`    | 80, 443, 22, 2222                              | Entry point for `http://gitskiff.test` and git SSH; 443 reserved for optional HTTPS                                       |

If one process exits, foreman stops all of them. The fix is to restart `bin/dev`. The four Go processes are `docker run` in the foreground (`bin/dev-go <service>`): Ctrl+C stops the containers and `--rm` removes them; the next start creates new ones from the current images and `.env`.

## Testing

Details, suite inventory and conversion status: [testing.md](../testing/testing.md) — the full contract also lives there ("How tests run"). Day to day there is **one** runner: the standard rails test command, executed on a freshly rebuilt test database with the `Procfile.test` dependency stack around it.

### Run everything (unit + integration)

```shell
bin/test                                            # rebuild gitskiff_test + run all tests
bin/test test/integration/api/v2/users_test.rb      # one file
bin/test test/models test/services                  # a selection
bin/test --name=/events/                             # minitest args pass through
```

`bin/test` is the `Procfile.test` counterpart of `bin/dev`: foreman starts every dependency, the `test` process waits for the gitaly (`bin/rails integration:db`), rebuilds `gitskiff_test` from scratch (drop / create / **migrate** an empty database + demo fixtures from `db/seeds`), then runs `bin/rails test` — unit and integration suites alike. When the test process exits, foreman kills the whole stack, `--rm` minio container included. Test data is prepared by the cases themselves (`IntegrationTests::Fixtures`); the run result is all you need to look at.

| Process             | Port                              | What                                                                                                                                                                                                                                                                                                                                                                                                                            |
| ------------------- | --------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `internal-api-stub` | 9999                              | Stand-in for the Rails internal API — gitaly's receive hooks call back into Rails on every ref update. Service writes get allow-all answers; the checks of real git-client pushes are forwarded to the in-process Rails app (see `test/support/integration/internal_api_stub.rb`)                                                                                                                                                  |
| `gitaly`            | 9998                              | Integration gitaly: own storage `tmp/integration_repositories` (wiped every run — dev repositories are never touched), own hooks tree `tmp/integration_hooks` (pre-receive / update point at the stub, Gitaly delivers push receipts to Rails; the custom post-receive is a no-op)                                                                                                                                                     |
| `http-gate`         | 9996                              | Git smart HTTP for the git-client cases (`test/integration/git/`, PAT in the remote URL); authorizes against the Rails app the test process serves in-process on 9997 (`IntegrationTests::RailsServer`). Logs in `tmp/integration_gate_logs/`                                                                                                                                                                                   |
| `nginx`             | 127.0.0.1:9993 (HTTP), 9992 (SSH) | The client entry point: the production `docker/nginx` config (upstreams from `docker/nginx/test/`) in the production `nginx:alpine` image, so git, LFS and SSH cases pass the gateway rules like real clients. `bin/integration-nginx` picks the container network (`host` on Linux Docker Engine / CI, `bridge` on macOS and Docker Desktop; override with `INTEGRATION_NGINX_NETWORK`). Logs in `tmp/integration_nginx_logs/` |
| `minio`             | 127.0.0.1:9100, console 9101      | Throwaway `--rm` container (never the `bin/dev` one); the test process overrides `MINIO_ENDPOINT` to it. Buckets are created on demand                                                                                                                                                                                                                                                                                          |
| `test`              | –                                 | `RAILS_ENV=test bin/rails integration:db && bin/rails test ${TEST_ARGS}` — configured by [config/environments/test.rb](../../config/environments/test.rb)                                                                                                                                                                                                                                                                                    |

Prerequisites: Redis reachable (fail-fast), the natively built git-hook binaries (`make -C golang/git-hook`, which builds libgit2 on the first run) built once — the test stack does not use the `:dev` images `bin/dev` runs. `bin/test` rebuilds gitaly, the http-gate, the ssh-gate and lfsd itself whenever their Go sources are newer than the binaries (a gitaly older than `lib/gitaly/client` answers "unknown method" to every new RPC); `golang/build-all.sh` builds everything with the toolchain / proxy preflight. Secrets need no setup — `bin/gen-secrets` fills anything `.env` leaves unset. Docker must be running (minio and nginx are containers). `test/integration/nginx/large_transfer_test.rb` pushes objects above nginx's 100 MB body cap; set `INTEGRATION_LARGE_TRANSFERS=0` to skip it locally.

To run the same checks in an isolated Jenkins, see [Optional: Jenkins CI](#optional-jenkins-ci).

### Optional: Jenkins CI

A Jenkins stack (controller, build agent, Docker-in-Docker daemon, local Registry) can run next to `bin/dev`. It runs rubocop, i18n, the API docs check, Go tests and `bin/test` in containers, so nothing touches your local databases. It needs Docker (OrbStack or Docker Desktop) and is entirely optional: plain `bin/dev` never starts it. Architecture, images and troubleshooting: [jenkins_ci.md](jenkins_ci.md).

#### One-time setup

1. The native setup above works (`bin/dev` serves `http://gitskiff.test`).
2. Build the Jenkins images and the check image: `docker/build-ci.sh`.
3. Optionally set in the root `.env` (Jenkins section of `.env.example.dev`), which `bin/dev --ci` passes on through foreman:

   ```shell
   JENKINS_ADMIN_PASSWORD=<password>    # empty: gitskiff-dev-jenkins
   CI_SEED_REPO=<team>/<repo>           # empty: demo-team/gitskiff
   ```

   Nothing else: every `bin/dev --ci` start runs the idempotent `bin/rails ci:seed`, which creates the `jenkins-ci` bot user, its token, the team's Jenkins integration and the repository binding, and hands Jenkins its checkout credential ([jenkins_ci.md](jenkins_ci.md#seeding)).

#### Start and stop

```shell
bin/dev --ci                 # dev stack + Jenkins (Procfile.dev "jenkins", bin/dev-jenkins)
docker/build-ci.sh --push    # once Jenkins is up: publish the check image to its registry
```

Repeat the push after changing `docker/Dockerfile.ci` or `Gemfile.lock`. Ctrl+C in the `bin/dev` terminal stops Jenkins too. Without the images the `jenkins` process only prints a hint and stays idle, so a missing build never takes the dev stack down. Data lives in `tmp/docker-ci`.

#### Where to find each component

| Component                   | Access                                                                                                                 |
| --------------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| Gitskiff                    | `http://gitskiff.test`                                                                                                 |
| Jenkins UI                  | `http://localhost:8080`, user `admin`, password `JENKINS_ADMIN_PASSWORD`; builds: **gitskiff → Build with Parameters** |
| Build agent `jenkins-agent` | no host port; **Manage Jenkins → Nodes → docker-agent**, or `docker/compose.sh ci exec -u jenkins jenkins-agent bash`  |
| Build daemon (DinD)         | no host port; `docker/compose.sh ci exec docker docker ps`                                                             |
| Image registry              | `127.0.0.1:5001`; contents: `curl -s http://127.0.0.1:5001/v2/_catalog`                                                |
| Stack logs                  | `tmp/jenkins_logs/compose.log`; one service: `docker/compose.sh ci logs -f jenkins`                                    |
| Container status            | `docker/compose.sh ci ps`                                                                                              |

`bin/dev --ci` runs the standalone stack (Compose project `gitskiff-ci`), hence `docker/compose.sh ci ...` for every command above. Jenkins reaches this `bin/dev` as `gitskiff.test` through `host-gateway`. Check checkout access once the stack is up:

```shell
docker/compose.sh ci exec -u jenkins jenkins-agent git ls-remote http://gitskiff.test/<owner>/<repo>.git
```

#### Without bin/dev

`docker/compose.sh ci up -d` starts the same stack on its own (stop: `docker/compose.sh ci down`). It reads its settings from the optional, git-ignored `docker/.env.ci` (template `docker/.env.ci.example`) instead of the root `.env`; once that file exists it must also set `DATA_DIR`. Apply setting changes with `docker/compose.sh ci up -d jenkins`. Daily usage and troubleshooting: [jenkins_ci.md](jenkins_ci.md#daily-usage).

### Quick unit-only runs

A bare `bin/rails test …` works for everything that needs no gitaly writes; integration files then skip with a pointer to `bin/test`. It also skips the DB rebuild, so keep the schema current yourself:

```shell
RAILS_ENV=test bin/rails db:migrate   # first, if migrations are pending
bin/rails test test/services
bin/rails test test/mailers/dispatcher/mailer_test.rb:12
```

### Lint

`bin/lint` (`bin/lint --fix` to format) — [coding_rules/lint.md](../coding_rules/lint.md).

### API spec check

```shell
bin/rails api:docs:check    # docs/api/v2/ in sync with routes and scopes
```

## Local hostname: gitskiff.test

Use `gitskiff.test` exclusively for local development; `gitskiff.com` is the project demo domain. Customer deployments use their own configured domain, as explained in [Customer domains and the demo environment](deployment.md#customer-domains-and-the-demo-environment). The reserved `.test` suffix avoids the mDNS/Bonjour resolution used by `.local`, and separates local cookies from deployed instances.

In development the app is browsed (and cloned from) at `http://gitskiff.test`, without a port or certificate. The name resolves to your own machine and a dev nginx container on port 80 fans requests out to the local processes. Port 443 is reserved for optional [Local HTTPS](#local-https), with no TLS listener enabled by default.

### Request path

```
browser / git client
  │  gitskiff.test → 127.0.0.1          (/etc/hosts)
  ▼
:80 / :22 / :2222 on the host          (:443 reserved for optional HTTPS)
  ▼
gitskiff-nginx container               (Procfile.dev "nginx", docker/nginx/ + env dir dev/)
  ├─ /<owner>/<repo>/info/refs,
  │  git-upload-pack, git-receive-pack,
  │  info/lfs/…                        → host.docker.internal:3001  http-gate
  │                                      (LFS: authorized, then signed to lfsd :3356)
  ├─ /mcp, /.well-known/oauth-
  │  protected-resource/mcp            → host.docker.internal:3005  gitskiff-mcp
  ├─ /cable (WebSocket upgrade)        → host.docker.internal:3000  Rails / ActionCable
  ├─ /  (everything else)              → host.docker.internal:3000  Rails (puma)
  └─ stream :22 (host :22 and :2222)   → host.docker.internal:3002  ssh-gate
```

The Go containers (`gitaly`, `git-gate`, `lfsd`, `mcp`) call back into Rails the same way — `http://gitskiff.test/api/v1/internal/…` through this nginx, the name mapped to the host by `--add-host` in `bin/dev-go` — because development Rails admits its own host name only (`config.hosts`); they reach each other directly on the `gitskiff-dev` network (`gitaly-1:9999`, `lfsd:3356`).

The setup lives in four places: the host's `/etc/hosts`, `Procfile.dev`, the dev nginx config, and `config/environments/development.rb`.

### 1. Host machine: `/etc/hosts`

One-time manual entries:

```
127.0.0.1       gitskiff.test
127.0.0.1       gitaly-1
```

- The browser and git clients both resolve the name here, so clone URLs and LFS hrefs work from the terminal too.
- `gitaly-1` is the storage name the Docker stack uses (`GITALY_STORAGE_NAME` = the gitaly service hostname, see `docker/compose.yml`). Callers dial the storage name as a hostname on port 9999, so mapping it to loopback lets the native Rails and Sidekiq of a local `bin/dev` (or a local database whose `new_namespace_list` / repository storages already say `gitaly-1`) reach the local gitaly on its published loopback port without editing the data; the gate containers resolve the same name on the `gitskiff-dev` network, where it is the gitaly container's alias, exactly as under compose.
- No certificate setup is needed. Ports 80 and 443 must be free (443 is reserved for optional HTTPS; under OrbStack / Docker Desktop the owner shows as the Docker app) and Docker / OrbStack must be running.

### 2. `Procfile.dev`

`bin/dev` (foreman) starts two entries that matter here.

**`web:`**: `bundle exec rails s -p 3000 -b 0.0.0.0`

- The `0.0.0.0` bind lets the nginx container reach puma through the Docker gateway.
- A loopback-only bind (`127.0.0.1`) is unreachable from containers on Linux / WSL2.

**`nginx:`** runs `nginx:alpine` as `gitskiff-nginx`:

```
docker rm -f gitskiff-nginx || true      # idempotent: drop a leftover container
docker run --rm --name gitskiff-nginx \
  --add-host=host.docker.internal:host-gateway \
  -p 80:80 -p 443:443 -p 22:22 -p 2222:22 \
  -v $PWD/docker/nginx/nginx.conf:/etc/nginx/nginx.conf:ro \
  -v $PWD/docker/nginx/proxy_params:/etc/nginx/proxy_params:ro \
  -v $PWD/docker/nginx/conf.d:/etc/nginx/conf.d:ro \
  -v $PWD/docker/nginx/stream.d:/etc/nginx/stream.d:ro \
  -v $PWD/docker/nginx/dev:/etc/nginx/env:ro \
  nginx:alpine
```

- **`-p 80:80` / `-p 443:443`**: web and git HTTP on 80; 443 is reserved but only serves requests after explicitly enabling TLS.
- **`-p 22:22` / `-p 2222:22`**: git SSH on both host ports.
- **`--add-host`**: maps `host.docker.internal` to the host. Linux / WSL2 needs this; Docker Desktop and OrbStack provide the name natively, and the flag is harmless there.
- **Volumes**: the config is mounted read-only. After editing it, validate and reload nginx (`docker exec gitskiff-nginx nginx -t && docker exec gitskiff-nginx nginx -s reload`) or restart the container; restarting `bin/dev` alone reuses a running container without reloading it.

The upstream processes come from the same file: `http-gate` (:3001) and `ssh-gate` (:3002) in one `git-gate` container, `lfs` (:3356), `mcp` (:3005) — each a `bin/dev-go <service>` entry, a `docker run` of the `:dev` image on the `gitskiff-dev` network with `--add-host=host.docker.internal:host-gateway` and `--add-host=gitskiff.test:host-gateway`. The latter is how the services reach the Rails internal API: through this nginx as `http://gitskiff.test`, the one host name development Rails admits (`config.hosts`, [4. `config/environments/development.rb`](#4-configenvironmentsdevelopmentrb)), the same way the Jenkins stack reaches `bin/dev`.

### 3. nginx config: `docker/nginx/`

Development runs the same nginx config as the production `gateway` service. Only the env directory mounted at `/etc/nginx/env` differs: `docker/nginx/dev/` here, `docker/nginx/prod/` in compose.

| File                                          | Role                                                                                                                                                                                                      |
| --------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `nginx.conf`                                  | Top level (shared): logs to stdout/stderr, `client_max_body_size 100m`, gzip; includes `env/upstreams.conf` + `conf.d/*.conf` in `http {}` and `env/ssh_upstream.conf` + `stream.d/*.conf` in `stream {}` |
| `conf.d/gitskiff.conf`                        | The web vhost (shared)                                                                                                                                                                                    |
| `stream.d/ssh.conf`                           | TCP proxy for git SSH (shared): `listen 22` → upstream `gitskiff_ssh`                                                                                                                                     |
| `proxy_params`                                | Proxy headers and buffer sizes shared by every location                                                                                                                                                   |
| `dev/upstreams.conf`, `dev/ssh_upstream.conf` | Upstreams on the host: `host.docker.internal:3000` (Rails), `:3001` (http-gate), `:3005` (mcp), `:3002` (ssh-gate)                                                                                        |
| `dev/tls.conf.example`                        | Optional 443 listener with the mkcert certificate; copy to gitignored `dev/tls.conf` to enable                                                                                                            |
| `dev/certs/`                                  | Optional mkcert certificate and key, gitignored ([Local HTTPS](#local-https))                                                                                                                             |

**`conf.d/gitskiff.conf`**: `listen 80 default_server;` plus `include env/tls*.conf` (optional 443 listener), `server_name _;`. The wildcard does not match `tls.conf.example`, so HTTP needs no certificate.

- Both listeners serve the same locations; nothing redirects http to https.
- `default_server` + `server_name _` make it the catch-all, so `http://127.0.0.1` and any hostname work.
- Locations, most specific first:

  | Location                                                | Upstream                                                                                                                                          |
  | ------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
  | `^~ /assets/`                                           | Files baked into the `gitskiff/gateway` image (container stacks only); falls through to Rails when the file is missing, which is always the case here |
  | `~ ^/[^/]+/[^/]+/info/lfs/`                             | `gitskiff_gate` (http-gate, which authorizes and signs the request on to lfsd); body size unlimited, buffering off, 600s timeout                  |
  | `~ …/(info/refs\|git-upload-pack\|git-receive-pack)$`   | `gitskiff_gate` (http-gate); body size unlimited, buffering off, 300s timeout. These paths don't exist in Rails routes                            |
  | `= /mcp`, `= /.well-known/oauth-protected-resource/mcp` | `gitskiff_mcp`; buffering off and 1h timeouts on `/mcp` for SSE streams. The API's metadata (`…/api/v2`) stays on Rails                           |
  | `= /cable`                                              | `gitskiff_rails`, with `Upgrade` / `Connection "upgrade"` headers and 1h timeouts (ActionCable / Turbo Streams: inbox, delivery-page refreshes)   |
  | `^~ /api/`                                              | `gitskiff_rails`; 120s timeout; its 5xx are never replaced (JSON error bodies are the API contract)                                              |
  | `/`                                                     | `gitskiff_rails`; 120s timeout. In prod `env/error_pages.conf` swaps Rails 500 / 502–504 for the static error pages; dev and test have no such file, so the Rails debug page shows |
  | `^~ /_errors/`                                          | `internal`: the static error pages of the gateway image, reachable only through `error_page`                                                     |

  Regex locations win over the `/` prefix, so normal web traffic is unaffected.

- Dev upstreams are static and resolved once at load through `--add-host`. Don't switch them to `resolve`: the default bridge network has no DNS at 127.0.0.11 (production uses `resolve` on the compose network).

**`proxy_params`**

- **`Host $host`**: Rails receives `Host: gitskiff.test` unchanged, which is why `config.hosts` (below) is needed.
- **`X-Forwarded-Proto $scheme`**: tells Rails whether the request came in over https.
- **`X-Real-IP`, `X-Forwarded-For`, `X-Request-Id`**: the TCP peer Rails logs is the Docker gateway (e.g. `192.168.215.1`), not your browser.
- **`proxy_http_version 1.1`**: needed for WebSocket upgrades and chunked git streams.
- **Larger `proxy_buffer_size` / `proxy_buffers`**: Rails responses can carry big headers, and the 4k default causes "upstream sent too big header" 502s.

### 4. `config/environments/development.rb`

Copied from `development.rb.example` and gitignored. Two lines make the proxied hostname acceptable to Rails:

```ruby
# Host authorization: unknown Host headers get "Blocked hosts". Ports are
# ignored, so this covers http://gitskiff.test and http://gitskiff.test:3000.
config.hosts << 'gitskiff.test'

# ActionCable checks the page origin on WebSocket upgrade; without this,
# live updates silently stop on gitskiff.test pages.
config.action_cable.allowed_request_origins = [ %r{\Ahttps?://(localhost|127\.0\.0\.1|gitskiff\.test)(:\d+)?\z} ]
```

Production gets the origins from `CABLE_ALLOWED_ORIGINS` instead (default `https://$GITSKIFF_HOST`, `config/environments/production.rb`).

### Other places the hostname appears

None of these are needed for routing, but they decide which links Rails and the gates hand out.

**`.env` `GITSKIFF_HOST=gitskiff.test`**

- The single source of truth for the public host / protocol / port: `config/settings.rb` is the only file that reads `GITSKIFF_HOST` (default `localhost`, optional `host:port` suffix for non-standard ports) and `GITSKIFF_PROTOCOL` (`http` or `https`, anything else fails fast at boot).
- From that pair it derives `gitskiff.host`, `port` / `https` / `use_https`, the default URL `http://gitskiff.test` (no port), and `ssh_host`. No other file reads the pair or defaults a hostname: environment configs (`config.hosts`, ActionCable origins, mailer URL options) derive from `Settings` too.
- These values feed:
  - route URL helpers (`config/routes.rb` `default_url_options`);
  - mailer links (`ApplicationMailer`);
  - webhook payload URLs (`app/services/event_bus/serializers/entities/base.rb`);
  - inbox link checks;
  - clone URLs;
  - the OAuth issuer and the MCP resource URL (`OauthResources`); the mcp container's entrypoint renders `docker/mcp/mcp.yml.tmpl` with the same URLs from `GITSKIFF_PROTOCOL` and `GITSKIFF_HOST`, which `bin/dev-go` passes in.

**`Settings.gitskiff.hosts`** (derived by `config/settings.rb`; dev default: `gitskiff.test`, `localhost:3000`, `gitskiff.test:3000`)

- Every host(:port) form the app answers on: the bare host covers the nginx vhost, the `:3000` entries cover direct puma access.
- Used for Markdown reference links (`Markdown::ExternalLinks`), and URL-blocker internal-web exemptions (`Gitskiff::UrlBlocker`).

**lfsd `EXTERNAL_URL`** (`docker/lfsd/lfsd.ini.tmpl`, rendered by the lfsd container's entrypoint from `GITSKIFF_PROTOCOL` and `GITSKIFF_HOST`)

- The public http-gate route (nginx routes `/info/lfs/` to http-gate, which signs the request on to lfsd), not lfsd itself. It follows `GITSKIFF_PROTOCOL`, so it turns https when opting in to HTTPS. (SSH remotes do not use it: ssh-gate reaches lfsd directly through `lfs.server` in the gate template, as `http://lfsd:3356` on the `gitskiff-dev` network.) The native template `golang/git-lfs/config/lfsd.dev.ini.tmpl` keeps a literal `http://gitskiff.test` for running a natively built lfsd by hand only.

`http://localhost:3000` still reaches Rails directly, bypassing nginx. Pages work there, but git over HTTP and LFS don't (those paths only exist in nginx), and generated links still point at `gitskiff.test`.

### Using a different hostname

Change all of these together, then restart `bin/dev`:

| Where                                             | What                                                                                                                                       |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ |
| `/etc/hosts`                                      | the mapped name                                                                                                                            |
| `.env`                                            | `GITSKIFF_HOST` (the Rails host allowlist, ActionCable origins, clone URLs and every generated link derive from it; the Go containers get it from `bin/dev-go` — nothing else to edit) |
| `docker/nginx/dev/tls.conf` (optional HTTPS only) | certificate and key filenames for the new hostname                                                                                         |
| `docker/nginx/dev/certs/` (optional HTTPS only)   | generate a new certificate with mkcert; renaming the old certificate does not change its names                                             |
| Git remotes and client configuration              | update local clone URLs, host-specific Git CA configuration, and SSH host aliases                                                          |
| MCP clients                                      | update the server/resource URL; sign in again because OAuth tokens are resource-bound                                                     |

When migrating an existing checkout from the demo domain to the local one:

1. Replace the loopback `gitskiff.com` mapping in `/etc/hosts` with `gitskiff.test`. Keep the demo name out of local hosts overrides.
2. Set `GITSKIFF_HOST=gitskiff.test` and `GITSKIFF_PROTOCOL=http` in the local `.env`. Only use HTTPS and CA settings when explicitly opting in. The Rails host allowlist, ActionCable origins and every generated URL derive from these values — nothing else to align.
3. Update existing local Git remotes (for example, `git remote set-url origin git@gitskiff.test:owner/repo.git`) and MCP client URLs. Existing seed/admin email identities do not need to change.
4. Stop `bin/dev`, then start it again to render the gate/LFS/MCP configurations. If the development nginx container is already running, reload it with `docker exec gitskiff-nginx nginx -t && docker exec gitskiff-nginx nginx -s reload`; `bin/dev-container` reuses the existing container.
5. Sign in to the website and authorize MCP clients again. Use a DIRECT proxy rule for `gitskiff.test`; leave public-domain traffic on its normal route.

### Troubleshooting

| Symptom                                                                             | Cause                                                                                                                                                                                                                                                                                                                                  |
| ----------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| "Blocked hosts: gitskiff.test"                                                      | `config.hosts << 'gitskiff.test'` missing from `development.rb`                                                                                                                                                                                                                                                                        |
| Site unreachable while a system proxy runs (Shadowrocket, Surge, Clash, …)          | The proxy resolves `gitskiff.test` on its remote side, where the `/etc/hosts` entry does not exist. Add a DIRECT rule for the name (Shadowrocket: config → rules → `DOMAIN-SUFFIX,gitskiff.test,DIRECT`, and `IP-CIDR,127.0.0.0/8,DIRECT,no-resolve` for the loopback range), or switch the proxy off while working on the local stack |
| Connection refused on `http://gitskiff.test`                                        | nginx container not running (Docker / OrbStack down, or port 80 taken — check with `lsof -nP -iTCP:80 -sTCP:LISTEN`)                                                                                                                                                                                                                   |
| nginx exits with `cannot load certificate "/etc/nginx/env/certs/gitskiff.test.pem"` | Optional `dev/tls.conf` enabled without a certificate; remove that local config to use default HTTP, or complete [Local HTTPS](#local-https)                                                                                                                                                                                           |
| 502 Bad Gateway                                                                     | Rails / gate on the host not up yet, or not bound to `0.0.0.0`                                                                                                                                                                                                                                                                         |
| Pages load but nothing updates live                                                 | ActionCable origin rejected (`allowed_request_origins`) or the `/cable` location missing                                                                                                                                                                                                                                               |
| Links in mail / webhooks point at `localhost`                                       | `GITSKIFF_HOST` not set in `.env`                                                                                                                                                                                                                                                                                                      |

## Local HTTPS

HTTPS is **opt-in**, intended for Claude MCP testing rather than ordinary
development. Claude Code refuses a non-HTTPS token endpoint unless the host
is `localhost`. To enable `https://gitskiff.test`, use a certificate from
[mkcert](https://github.com/FiloSottile/mkcert), a local CA trusted only on
your machine. HTTP on port 80 keeps working, including HTTP Git remotes.

### Setup

1. Install mkcert (`brew install mkcert` on macOS; on Linux use the mkcert release binary and `libnss3-tools` for browser trust). Create and trust the local CA, once per machine. It asks for your password: the CA goes into the macOS keychain (Safari, Chrome, curl) and, if installed, Firefox.

   ```shell
   mkcert -install
   ```

2. Issue the certificate into `docker/nginx/dev/certs/` (gitignored). Valid for about two years; rerun to renew.

   ```shell
   mkdir -p docker/nginx/dev/certs
   mkcert -cert-file docker/nginx/dev/certs/gitskiff.test.pem \
          -key-file  docker/nginx/dev/certs/gitskiff.test-key.pem \
          gitskiff.test localhost 127.0.0.1
   ```

3. Enable the optional nginx TLS listener:

   ```shell
   cp docker/nginx/dev/tls.conf.example docker/nginx/dev/tls.conf
   ```

4. Set `GITSKIFF_PROTOCOL=https` in `.env` and restart `bin/dev` to regenerate
   the MCP config and Rails URLs. If nginx is already running, validate and
   reload it too:

   ```shell
   docker exec gitskiff-nginx nginx -t && docker exec gitskiff-nginx nginx -s reload
   ```

The private key of the CA (`$(mkcert -CAROOT)/rootCA-key.pem`) can sign certificates for any site your machine trusts. Never share it or commit it.

### Return to default HTTP

Set `GITSKIFF_PROTOCOL=http` in your local `.env` and remove the optional
`docker/nginx/dev/tls.conf` if you created it. Restart `bin/dev` and reload
nginx as above; `bin/dev-container` reuses an already-running container.
Generated Rails and MCP URLs then use HTTP. If you set `GITSKIFF_MCP_URL`
explicitly, clear it or change it to `http://gitskiff.test/mcp`. Reauthorize
MCP clients after changing their resource URL; Claude Code testing requires
opting back in to HTTPS.

Existing Git remotes keep their saved URL. In the local clone you are pushing:

```shell
git remote set-url origin http://gitskiff.test/demo-team/gitskiff.git
git push origin main
```

HTTP does not require a CA or disabling Git's certificate verification.

### What changes with `GITSKIFF_PROTOCOL=https`

- Every URL Rails hands out is https: links, mails, webhooks, clone URLs, the OAuth issuer and endpoints, and the MCP resource `https://gitskiff.test/mcp`.
- gitskiff-mcp's `public_url` and `authorization_server` follow (rendered by the mcp container's entrypoint from the values `bin/dev-go` passes on start).
- OAuth tokens are bound to the resource URL. Tokens issued under http stop working for MCP; clients sign in again.
- lfsd's `EXTERNAL_URL` follows too, but the LFS object hrefs it hands out are presigned MinIO URLs on `http://gitskiff.test:9000` — plain HTTP either way in dev — and ssh-gate reaches lfsd as `http://lfsd:3356` inside the docker network (see [Other places the hostname appears](#other-places-the-hostname-appears)).

### Clients that don't read the keychain

Tools with their own CA bundle need the mkcert root CA explicitly. `$(mkcert -CAROOT)/rootCA.pem` is the file (on macOS `~/Library/Application Support/mkcert/rootCA.pem`).

| Client                                            | Setting                                                                                                                                                                                                                                                                                                                                                                   |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Claude Code (and other Node-based MCP clients)    | Start it with `NODE_EXTRA_CA_CERTS="$(mkcert -CAROOT)/rootCA.pem" claude`, or export the variable in your shell profile. It takes a single file: if it already points at another CA (e.g. a corporate proxy CA), concatenate both into one bundle and point it there. Register the server as `claude mcp add -s user --transport http gitskiff https://gitskiff.test/mcp` |
| git (Homebrew / OpenSSL builds)                   | `git config --global http."https://gitskiff.test/".sslCAInfo "$(mkcert -CAROOT)/rootCA.pem"`; scoped to this host, other remotes keep the system CAs                                                                                                                                                                                                                      |
| Ruby / curl scripts in general                    | `SSL_CERT_FILE` / `--cacert` with the same file                                                                                                                                                                                                                                                                                                                           |

### Troubleshooting

| Symptom                                                                                                     | Cause                                                                            |
| ----------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------- |
| Browser shows "Your connection is not private"                                                              | `mkcert -install` not run, or the certificate was issued by another machine's CA |
| Claude Code: `Refusing to send credentials to non-https token endpoint`                                     | `GITSKIFF_PROTOCOL` not `https`, or the server was registered with an http URL   |
| Claude Code / git: `unable to verify the first certificate`, `self signed certificate in certificate chain` | The client doesn't trust the mkcert CA, see the table above                      |
| MCP 401 right after switching to https                                                                      | Token bound to the old http resource. Sign in again (`/mcp` → Authenticate)      |

## Frontend

Rails 8 Turbo + Stimulus + Tailwind CSS (Propshaft, Importmap).

| Path                            | Purpose               |
| ------------------------------- | --------------------- |
| `app/views/`                    | ERB templates         |
| `app/javascript/application.js` | JS entrypoint         |
| `app/javascript/controllers/`   | Stimulus controllers  |
| `config/importmap.rb`           | Importmap pins        |
| `vendor/javascript/`            | Vendored JS libraries |

## Permissions

Controllers and the API use [Pundit](https://github.com/varvet/pundit) policies (`app/policies/`). See also [repo_permissions.md](../design/repo_permissions.md).
