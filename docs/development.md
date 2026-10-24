# Local Development

This is the native `bin/dev` workflow. To start **all services in containers**
without installing Ruby, Go, PostgreSQL, or Redis locally, use
[Docker development](docker_development.md) instead. The two modes have
separate data/settings and must not run on the same host ports simultaneously.

This guide rebuilds a complete development environment from a fresh clone: web, git over HTTP / SSH, LFS, mail, webhooks and the MCP server, served at `https://gitskiff.test` (and still `http://gitskiff.test`).

Secrets are never written here. Each one names its source: a generator command, a committed dev default, or "pick any value".

## Quick start

Once the one-time setup below is done, day-to-day development is three commands:

```shell
bundle install        # after pulling gem changes
golang/build-all.sh   # after pulling Go changes; preflights the toolchain
bin/rails db:migrate  # after pulling migrations
bin/dev               # starts everything; open https://gitskiff.test
```

`bin/dev` (foreman) starts the whole stack — Rails, Sidekiq, Gitaly, the Go gateways, LFS, MCP, MinIO, Mailpit and the dev nginx — and re-renders every service config from the `.tmpl` templates on each start. It does **not** compile anything: the Go binaries under `golang/*/_build/` must be built first ([Go services](#5-go-services)) and rebuilt after pulling Go changes, the same way `bundle install` covers the Ruby side. Production deployment (Docker) is a separate flow: [deployment.md](deployment.md).

## Prerequisites

### macOS

```shell
brew install gcc cmake zstd openssl postgresql@14 redis libsodium re2 icu4c shared-mime-info gettext go mkcert
brew services start postgresql@14
brew services start redis
```

- `gettext` provides `envsubst`, which renders the Go service configs at startup.
- `go` must be 1.26+.
- `mkcert` issues the local TLS certificate, see [Local HTTPS](#local-https).

### Ubuntu 22.04

```shell
apt-get install -y --no-install-recommends \
  build-essential libjemalloc-dev libre2-dev cmake \
  libsodium-dev libpq-dev libssl-dev libvips-dev \
  python3-docutils procps logrotate gettext-base \
  postgresql-14 redis-server
```

Install Go 1.26+ from https://go.dev/dl/, and mkcert from https://github.com/FiloSottile/mkcert (release binary, plus `libnss3-tools` for Firefox / Chrome).

### Both

- **Ruby 4.0.2** through RVM: `rvm install 4.0.2 && rvm use 4.0.2`.
- **git-lfs 3.0+** (`brew install git-lfs` / `apt-get install git-lfs`): LFS over SSH uses only the pure-SSH `git-lfs-transfer` protocol.
- **Docker**: OrbStack or Docker Desktop on macOS. It runs the MinIO, Mailpit and nginx processes of `bin/dev`.
- **Host ports** that must be free: 80, 443, 22 and 2222 (nginx), 3000–3002, 3005 and 3356 (Rails and the Go services), 9000/9001 (MinIO), 1025/8025 (Mailpit), 9999 (Gitaly).
  - Port 22 clashes with macOS Remote Login (sshd). Either turn Remote Login off, or use port 2222 only and drop `-p 22:22` from `Procfile.dev`.

## Setup

### 1. Gems

```shell
bundle install
```

### 2. Config files

Copy these gitignored templates. They are per machine and never committed:

```shell
cp .env.example .env
cp config/environments/development.rb.example config/environments/development.rb
```

| File | Committed? | Notes |
|------|------------|-------|
| `.env` (from `.env.example`) | no | Every machine-specific value and secret, see [step 3](#3-fill-in-env) |
| `config/environments/development.rb` (from `.example`) | no | Use it as is. It already allows `gitskiff.test` and its ActionCable origin ([below](#4-configenvironmentsdevelopmentrb)) |
| `config/environments/test.rb` | yes | Committed — the test environment is shared infrastructure (the integration suites depend on its gitaly storage branch and `redis_cratos`), not per-machine config |
| `config/database.yml` | yes | Reads `DB_*` from `.env` |
| `config/settings.yml` | yes | Main app config under `gitskiff:`. Secrets come from ENV |
| `config/access_secret_key.yml` | yes | RSA key slots, filled from the `ASK_*` variables in `.env` |

`bin/dev` loads `.env` through foreman. A plain `bin/rails …` loads it through dotenv. Restart `bin/dev` after editing `.env`.

### 3. Fill in `.env`

`.env.example` documents every variable inline. What each group needs:

| Group | Variables | What to set |
|-------|-----------|-------------|
| Database | `DB_HOST`, `DB_PORT`, `DB_USERNAME`, `DB_PASSWORD`, `DB_NAME`, `DB_NAME_TEST` | Your local PostgreSQL role. A Homebrew install's superuser is usually your macOS username with an empty password. `DB_PASSWORD` is also rendered into `gitaly.toml` |
| Redis | `REDIS_URL` | `redis://localhost:6379`. Rails, Sidekiq, the post-receive hook and lfsd share it |
| Puma | `PORT`, `WEB_CONCURRENCY`, `RAILS_MAX_THREADS`, `PIDFILE`, `PUMA_STATE` | Keep the defaults |
| Paths | `GITSKIFF_REPOS_PATH`, `GITALY_STORAGE_PATH` | **The same absolute directory** for both, e.g. `~/work/data/repositories` written out in full |
| | `MINIO_DATA_PATH` | Any absolute directory, the MinIO data volume |
| | `GITALY_BIN_DIR` | `<repo>/golang/gitaly/_build/bin` |
| | `GITALY_LOG_DIR` | `<repo>/golang/gitaly/logs` |
| | `GITSKIFF_HOOK_DIR` | `<repo>/golang/git-hook/_build` |
| | `GITALY_GIT_BIN_PATH` | Output of `which git` |
| Host | `GITSKIFF_HOST`, `GITSKIFF_PROTOCOL` | `gitskiff.test` and `https`, see [Local hostname](#local-hostname-gitskifftest) and [Local HTTPS](#local-https). `http` works without a certificate, but OAuth clients such as Claude Code then refuse to sign in |
| Gitaly | `GITALY_LISTEN_ADDR`, `GITALY_STORAGE_NAME`, `GITSKIFF_RAILS_URL` | Keep the defaults (`0.0.0.0:9999`, `127.0.0.1`, `http://localhost:3000`) |
| Internal secret | `GITSKIFF_INTERNAL_TOKEN` | Any random string, e.g. `openssl rand -hex 32`. Rails, Gitaly, both gates, the hooks and lfsd all read it from `.env`: the templates are re-rendered on every `bin/dev` start, so there is nothing to copy around. A stale rendered config shows up as 401s from `/api/internal/*` |
| LFS | `GITSKIFF_LFS_URL` | `http://127.0.0.1:3356` |
| SMTP | `SMTP_*` | Keep the defaults: `localhost:1025`, which is Mailpit, no auth |
| MinIO | `MINIO_ENDPOINT`, `MINIO_ACCESS_KEY`, `MINIO_SECRET_KEY`, `MINIO_REGION` | Keep the defaults. `minioadmin` / `minioadmin` matches the root user that `Procfile.dev` starts MinIO with |
| Record encryption | `ACTIVE_RECORD_ENCRYPTION_*` | **Required for webhooks**: `WebHook` encrypts `url`, `auth_secret` and `custom_headers`. Generate with `bin/rails db:encryption:init` and paste the three values. Don't change them later, or existing webhooks can't be decrypted |
| RSA keys | `ASK_UUID_PUBLIC_KEY`, `ASK_GITSKIFF_PUBLIC_KEY`, `ASK_POLICY_PRIVATE_KEY`, `ASK_POLICY_PUBLIC_KEY` | Feed `config/access_secret_key.yml` for RSA-signed requests (`Auth::RsaService`). The placeholders are enough for normal development. To get real values, generate a pair (see below) |
| Auto-generated | `SECRET_KEY_BASE`, `GITSKIFF_INTERNAL_TOKEN`, `ACTIVE_RECORD_ENCRYPTION_*`, `SSH_GATE_STATUS_TOKEN` | Optional: any left unset in `.env` are filled by `bin/gen-secrets` from stable files under `tmp/secrets/` — the `bin/dev` / `bin/integration-test` counterpart of `docker/secrets/init.sh`. Delete `tmp/secrets/` only if you accept invalidating whatever those keys signed or encrypted |

RSA key pair in the format `access_secret_key.yml` expects (Base64 of the PEM, like `Auth::RsaService#create_kes`):

```shell
bin/rails runner 'k = OpenSSL::PKey::RSA.generate(2048); puts "PRIVATE=#{Base64.strict_encode64(k.to_pem)}"; puts "PUBLIC=#{Base64.strict_encode64(k.public_key.to_pem)}"'
```

### 4. Local directories

```shell
source .env   # or substitute the paths by hand
mkdir -p "$GITSKIFF_REPOS_PATH" "$MINIO_DATA_PATH" "$GITALY_LOG_DIR"
```

### 5. Go services

Build all five once, and again after pulling Go changes. Each one writes into its own `_build/`:

```shell
golang/build-all.sh            # everything, with a toolchain / proxy preflight
golang/build-all.sh gitaly mcp # a subset
```

The script checks the toolchain first (go ≥ 1.26, make, git, a C compiler, cmake) and probes the Go module proxy, with hints for `GOPROXY` / `HTTPS_PROXY` when it is unreachable. Without it, the per-component commands are:

```shell
(cd golang/gitaly   && make)                     # gitaly + helpers  -> _build/bin
(cd golang/git-gate && make build)               # http-gate, ssh-gate -> _build/bin
(cd golang/git-lfs  && make build)               # lfsd -> _build/bin
(cd golang/mcp      && make build)               # gitskiff-mcp -> _build/bin
(cd golang/git-hook && make build && make hookd PREFIX=_build && mkdir -p _build/logs _build/config)
```

- **git-hook** fetches and builds libgit2 (cmake) on first build.
- **`make hookd`** creates the `<hook>.d/<hook>` symlinks that Gitaly's `custom_hooks_dir` expects.
- **Rendered configs** (`gitaly.toml`, `http-gate.yml`, `ssh-gate.yml`, `lfsd.ini`, `mcp.yml`, `git-hook/_build/config/*.yml`) are generated from the `*.tmpl` files by `bin/render-dev-configs` and `Procfile.dev` on every start. They are gitignored. Edit the templates, never the outputs.
- **ssh-gate's dev host key** is committed, so clients see the same host key on every dev machine.

### 6. Host machine

Add the hostnames to `/etc/hosts` (details in [Local hostname](#1-host-machine-etchosts)):

```
127.0.0.1       gitskiff.test
127.0.0.1       gitaly-1
```

### 7. TLS certificate

**Required before `bin/dev` can start.** The dev nginx container's 443
listener loads this certificate (`docker/nginx/dev/tls.conf`); without it
nginx dies with `[emerg] cannot load certificate … gitskiff.test.pem`,
exit code 1 — and because one exiting process stops the whole foreman
stack, `bin/dev` never comes up. The `certs/` directory is gitignored, so
every new machine (or a fresh clone) needs this step once.

Create the local CA and the certificate for nginx, see [Local HTTPS](#local-https):

```shell
mkcert -install
mkdir -p docker/nginx/dev/certs
mkcert -cert-file docker/nginx/dev/certs/gitskiff.test.pem \
       -key-file  docker/nginx/dev/certs/gitskiff.test-key.pem \
       gitskiff.test localhost 127.0.0.1
```

### 8. Database and seed data

```shell
bin/rails db:create db:schema:load
bin/rails db:seed
```

`db:seed` loads every file in `db/seeds/` in order. All of them are idempotent:

| Seed | Creates |
|------|---------|
| `001_admin_user.rb` | The super-admin account, unless one exists: `administrator` / `admin@gitskiff.com`, overridable with `ADMIN_USERNAME` / `ADMIN_EMAIL`. Initial password `gitskiff123` (`User::INITIAL_PASSWORD`), which must be changed at the first sign-in |
| `002_ticket_data.rb` | Ticket presets: priorities, states, types, fields |
| `003_team_roles.rb` | The five shared system team roles |

**Demo data** (`db/seeds/demo/`, not loaded by `db:seed`): a *Demo Team* owned
by the super admin, three members (`demo-alice` / `demo-bob` / `demo-carol`,
initial password `gitskiff123`, changed at the first sign-in), *Demo sprint* with one ticket per type and a few
knowledge-base documents in folders. The content explains the features it
uses and is ordinary data, small enough to edit or delete. Nothing it creates
publishes events or sends notifications.

- New databases get it once: `db:migrate` ends with `seeder:install`
  (`lib/tasks/seeder/install.rake`), which also loads the seeds above. A
  marker in `ar_internal_metadata` keeps it from running again; databases
  that already have a team are only marked. Not hooked in the test
  environment, and `db:schema:load` alone never runs it.
- The knowledge-base documents are git-backed and need the app server (Gitaly
  hooks call its internal API), so they are left pending and written by a
  background thread once Puma boots (`Seeder::DemoKnowledgeBase`, Puma
  `after_booted`), retrying until Gitaly is up. No Sidekiq needed.
- By hand: `bin/rails seeder:demo` (idempotent; needs the seeds above); its
  documents follow on the next app start, or right away with
  `bin/rails seeder:demo_kb` while the app server and Gitaly run.

### 9. First start

```shell
bin/dev
bin/rails setup:minio     # once, in a second terminal while bin/dev runs: creates the MinIO buckets and their policies
```

If nginx exits with `cannot load certificate … gitskiff.test.pem`, step 7
was skipped or the cert directory was cleaned — run it, then start again.

Open https://gitskiff.test, sign in as `administrator` and register your own user.

Next steps you can take from the UI:
- add an SSH key to push over SSH;
- create a personal access token (Settings → Access tokens) for HTTP git and the API.

## Run

```shell
bin/dev
```

`bin/dev` installs foreman if it is missing, then starts everything in `Procfile.dev`:

| Process | Port | What |
|---------|------|------|
| `web` | 3000 | Rails (puma), bound to `0.0.0.0` |
| `css` | – | Tailwind watcher |
| `worker` | – | Sidekiq. Queues: `post_receive`, `mailer`, `system_hook`, `repo_web_hook`, `common`, `default` |
| `gitaly` | 9999 | Git storage (gRPC). Renders its config and the hook configs first |
| `http-gate` | 3001 | Git smart HTTP |
| `ssh-gate` | 3002 | Git SSH |
| `lfs` | 3356 | LFS server |
| `mcp` | 3005 | MCP server for AI agents |
| `minio` | 9000, console 127.0.0.1:9001 | Object storage (LFS, attachments, avatars). Console login `minioadmin` / `minioadmin` |
| `mailpit` | 127.0.0.1:1025 SMTP, http://localhost:8025 UI | Catches every dev mail. Kept in memory only |
| `nginx` | 80, 443, 22, 2222 | Entry point for `https://gitskiff.test` / `http://gitskiff.test` and git SSH |

If one process exits, foreman stops all of them. The fix is to restart `bin/dev`.

## Testing

Details, suite inventory and conversion status: [testing.md](testing.md) — the full contract also lives there ("How tests run"). Day to day there is **one** runner: the standard rails test command, executed on a freshly rebuilt test database with the `Procfile.test` dependency stack around it.

### Run everything (unit + integration)

```shell
bin/integration-test                                            # rebuild gitskiff_test + run all tests
bin/integration-test test/integration/api/v2/users_test.rb      # one file
bin/integration-test test/models test/services                  # a selection
bin/integration-test --name=/events/                             # minitest args pass through
```

`bin/integration-test` is the `Procfile.test` counterpart of `bin/dev`: foreman starts every dependency, the `test` process waits for the gitaly (`bin/rails integration:db`), rebuilds `gitskiff_test` from scratch (drop / create / **migrate** an empty database + demo fixtures from `db/seeds`), then runs `bin/rails test` — unit and integration suites alike. When the test process exits, foreman kills the whole stack, `--rm` minio container included. Test data is prepared by the cases themselves (`IntegrationTests::Fixtures`); the run result is all you need to look at.

| Process | Port | What |
|---------|------|------|
| `internal-api-stub` | 9999 | Stand-in for the Rails internal API — gitaly's receive hooks call back into Rails on every ref update. Service writes get allow-all answers; the checks of real git-client pushes are forwarded to the in-process Rails app (see `lib/integration_tests/internal_api_stub.rb`) |
| `gitaly` | 9998 | Integration gitaly: own storage `tmp/integration_repositories` (wiped every run — dev repositories are never touched), own hooks tree `tmp/integration_hooks` (pre-receive / update point at the stub, post-receive enqueues onto Redis DB 15, drained by the test process) |
| `http-gate` | 9996 | Git smart HTTP for the git-client cases (`test/integration/git/`, PAT in the remote URL); authorizes against the Rails app the test process serves in-process on 9997 (`IntegrationTests::RailsServer`). Logs in `tmp/integration_gate_logs/` |
| `minio` | 127.0.0.1:9100, console 9101 | Throwaway `--rm` container (never the `bin/dev` one); the test process overrides `MINIO_ENDPOINT` to it. Buckets are created on demand |
| `test` | – | `RAILS_ENV=test bin/rails integration:db && bin/rails test ${TEST_ARGS}` — configured by [config/environments/test.rb](environments/test.rb) |

Prerequisites: Redis reachable (fail-fast), the gitaly binary (`golang/build-all.sh`) and the git-hook binaries (`make -C golang/git-hook`) built once. `bin/integration-test` rebuilds the http-gate itself whenever its Go sources are newer than the binary. Secrets need no setup — `bin/gen-secrets` fills anything `.env` leaves unset.

### Quick unit-only runs

A bare `bin/rails test …` works for everything that needs no gitaly writes; integration files then skip with a pointer to `bin/integration-test`. It also skips the DB rebuild, so keep the schema current yourself:

```shell
RAILS_ENV=test bin/rails db:migrate   # first, if migrations are pending
bin/rails test test/services
bin/rails test test/mailers/dispatcher/mailer_test.rb:12
```

### API spec check

```shell
bin/rails api:docs:check    # docs/api_v2/ in sync with routes and scopes
```

## Local hostname: gitskiff.test

Use `gitskiff.test` exclusively for local development; `gitskiff.com` is the project demo domain. Customer deployments use their own configured domain, as explained in [Customer domains and the demo environment](deployment.md#customer-domains-and-the-demo-environment). The reserved `.test` suffix avoids the mDNS/Bonjour resolution used by `.local`, and separates local cookies from deployed instances.

In development the app is browsed (and cloned from) at `https://gitskiff.test`, exactly like a production vhost, without a port. Nothing is published to the internet: the name resolves to your own machine and a dev nginx container on ports 443 and 80 fans requests out to the local processes. TLS is covered in [Local HTTPS](#local-https).

### Request path

```
browser / git client
  │  gitskiff.test → 127.0.0.1          (/etc/hosts)
  ▼
:443 / :80 / :22 / :2222 on the host   (Docker / OrbStack port publish)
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

The setup lives in four places: the host's `/etc/hosts`, `Procfile.dev`, the dev nginx config, and `config/environments/development.rb`.

### 1. Host machine: `/etc/hosts`

One-time manual entries:

```
127.0.0.1       gitskiff.test
127.0.0.1       gitaly-1
```

- The browser and git clients both resolve the name here, so clone URLs and LFS hrefs work from the terminal too.
- `gitaly-1` is the storage name the Docker stack uses (`GITALY_STORAGE_NAME` = the gitaly service hostname, see `docker/compose.yml`). Callers dial the storage name as a hostname on port 9999, so mapping it to loopback lets a local `bin/dev` (or a local database whose `new_namespace_list` / repository storages already say `gitaly-1`) reach the local gitaly without editing the data.
- Nothing else on the host is needed, but ports 80 and 443 must be free (check with `lsof -nP -iTCP:443 -sTCP:LISTEN`; under OrbStack / Docker Desktop the owner shows as the Docker app) and Docker / OrbStack must be running.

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

- **`-p 80:80` / `-p 443:443`**: web and git HTTP, plain and TLS.
- **`-p 22:22` / `-p 2222:22`**: git SSH on both host ports.
- **`--add-host`**: maps `host.docker.internal` to the host. Linux / WSL2 needs this; Docker Desktop and OrbStack provide the name natively, and the flag is harmless there.
- **Volumes**: the config is mounted read-only, so an edit only needs a restart of `bin/dev` (or `docker restart gitskiff-nginx`).

The upstream processes come from the same file: `http-gate` (:3001), `ssh-gate` (:3002), `lfs` (:3356), `mcp` (:3005).

### 3. nginx config: `docker/nginx/`

Development runs the same nginx config as the production `gateway` service. Only the env directory mounted at `/etc/nginx/env` differs: `docker/nginx/dev/` here, `docker/nginx/prod/` in compose.

| File | Role |
|------|------|
| `nginx.conf` | Top level (shared): logs to stdout/stderr, `client_max_body_size 100m`, gzip; includes `env/upstreams.conf` + `conf.d/*.conf` in `http {}` and `env/ssh_upstream.conf` + `stream.d/*.conf` in `stream {}` |
| `conf.d/gitskiff.conf` | The web vhost (shared) |
| `stream.d/ssh.conf` | TCP proxy for git SSH (shared): `listen 22` → upstream `gitskiff_ssh` |
| `proxy_params` | Proxy headers and buffer sizes shared by every location |
| `dev/upstreams.conf`, `dev/ssh_upstream.conf` | Upstreams on the host: `host.docker.internal:3000` (Rails), `:3001` (http-gate), `:3005` (mcp), `:3002` (ssh-gate) |
| `dev/tls.conf` | The 443 listener with the mkcert certificate |
| `dev/certs/` | The mkcert certificate and key, gitignored ([Local HTTPS](#local-https)) |

**`conf.d/gitskiff.conf`**: `listen 80 default_server;` plus `include env/tls*.conf` (the 443 listener), `server_name _;`

- Both listeners serve the same locations; nothing redirects http to https.
- `default_server` + `server_name _` make it the catch-all, so `http://127.0.0.1` and any hostname work.
- Locations, most specific first:

  | Location | Upstream |
  |----------|----------|
  | `^~ /assets/` | Files from the `assets_public` volume (production only); falls through to Rails when the file is missing, which is always the case in development |
  | `~ ^/[^/]+/[^/]+/info/lfs/` | `gitskiff_gate` (http-gate, which authorizes and signs the request on to lfsd); body size unlimited, buffering off, 600s timeout |
  | `~ …/(info/refs\|git-upload-pack\|git-receive-pack)$` | `gitskiff_gate` (http-gate); body size unlimited, buffering off, 300s timeout. These paths don't exist in Rails routes |
  | `= /mcp`, `= /.well-known/oauth-protected-resource/mcp` | `gitskiff_mcp`; buffering off and 1h timeouts on `/mcp` for SSE streams. The API's metadata (`…/api/v2`) stays on Rails |
  | `= /cable` | `gitskiff_rails`, with `Upgrade` / `Connection "upgrade"` headers and 1h timeouts (ActionCable / Turbo Streams: inbox, delivery-page refreshes) |
  | `/` | `gitskiff_rails`; 120s timeout |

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

- Read by `config/settings.yml` as `gitskiff.host` (default `localhost`).
- `GITSKIFF_PROTOCOL` sets `port` / `https` / `use_https` in `config/settings.yml`: `https` gives 443 and `true`, anything else 80 and `false`.
- From these, `config/initializers/1_settings.rb` derives the URL `https://gitskiff.test` (no port) and `ssh_host`.
- These values feed:
  - route URL helpers (`config/routes.rb` `default_url_options`);
  - mailer links (`ApplicationMailer`);
  - webhook payload URLs (`lib/event_bus/serializers/entities/base.rb`);
  - inbox link checks;
  - clone URLs;
  - the OAuth issuer and the MCP resource URL (`OauthResources`); `golang/mcp/config/mcp.dev.yml.tmpl` builds the same URLs from `GITSKIFF_PROTOCOL` and `GITSKIFF_HOST`.

**`config/settings.yml` `hosts`** (dev: `localhost:3000`, `gitskiff.test:3000`)

- The app's own hosts.
- Used for CORS origins (`config/application.rb`), Markdown reference links and URL-blocker exemptions.

**`golang/git-lfs/config/lfsd.dev.ini.tmpl` `EXTERNAL_URL`**

- Holds a literal `http://gitskiff.test` (the public http-gate route, not lfsd itself); it is not derived from `GITSKIFF_HOST`. It stays http on purpose: port 80 is still served, and git-lfs then needs no CA setup. (SSH remotes do not use it: ssh-gate reaches lfsd directly through `lfs.server` in `ssh-gate.dev.yml.tmpl`.)

`http://localhost:3000` still reaches Rails directly, bypassing nginx. Pages work there, but git over HTTP and LFS don't (those paths only exist in nginx), and generated links still point at `gitskiff.test`.

### Using a different hostname

Change all of these together, then restart `bin/dev`:

| Where | What |
|-------|------|
| `/etc/hosts` | the mapped name |
| `config/environments/development.rb` (+ `.example`) | `config.hosts`, `allowed_request_origins` |
| `.env` | `GITSKIFF_HOST` |
| `config/settings.yml` | `hosts` |
| `lfsd.dev.ini.tmpl` | literal `http://gitskiff.test` |
| `docker/nginx/dev/tls.conf` | certificate and key filenames for the new hostname |
| `docker/nginx/dev/certs/` | generate a new certificate with mkcert; renaming the old certificate does not change its names |
| Git remotes and client configuration | update local clone URLs, host-specific Git CA configuration, and SSH host aliases |
| MCP clients and MCP integration settings | update the server/resource URL and `MCP_E2E_BASE_URL`; sign in again because OAuth tokens are resource-bound |

When migrating an existing checkout from the demo domain to the local one:

1. Replace the loopback `gitskiff.com` mapping in `/etc/hosts` with `gitskiff.test`. Keep the demo name out of local hosts overrides.
2. Set `GITSKIFF_HOST=gitskiff.test` in the local `.env`; if configured, set `MCP_E2E_BASE_URL=https://gitskiff.test`. Keep the existing protocol and CA trust settings.
3. Generate the new certificate using [Local HTTPS](#local-https), and ensure the Rails host allowlist and ActionCable origin match the new name.
4. Update existing local Git remotes (for example, `git remote set-url origin git@gitskiff.test:owner/repo.git`) and MCP client URLs. Existing seed/admin email identities do not need to change.
5. Stop `bin/dev`, then start it again to render the gate/LFS/MCP configurations. If the development nginx container is already running, reload it with `docker exec gitskiff-nginx nginx -t && docker exec gitskiff-nginx nginx -s reload`; `bin/dev-container` reuses the existing container.
6. Sign in to the website and authorize MCP clients again. Use a DIRECT proxy rule for `gitskiff.test`; leave public-domain traffic on its normal route.

### Troubleshooting

| Symptom | Cause |
|---------|-------|
| "Blocked hosts: gitskiff.test" | `config.hosts << 'gitskiff.test'` missing from `development.rb` |
| Site unreachable while a system proxy runs (Shadowrocket, Surge, Clash, …) | The proxy resolves `gitskiff.test` on its remote side, where the `/etc/hosts` entry does not exist. Add a DIRECT rule for the name (Shadowrocket: config → rules → `DOMAIN-SUFFIX,gitskiff.test,DIRECT`, and `IP-CIDR,127.0.0.0/8,DIRECT,no-resolve` for the loopback range), or switch the proxy off while working on the local stack |
| Connection refused on `https://gitskiff.test` | nginx container not running (Docker / OrbStack down, or port 80 / 443 taken — check with `lsof -nP -iTCP:443 -sTCP:LISTEN`) |
| nginx exits with `cannot load certificate "/etc/nginx/env/certs/gitskiff.test.pem"` | Certificate not generated, see [Local HTTPS](#local-https) |
| 502 Bad Gateway | Rails / gate on the host not up yet, or not bound to `0.0.0.0` |
| Pages load but nothing updates live | ActionCable origin rejected (`allowed_request_origins`) or the `/cable` location missing |
| Links in mail / webhooks point at `localhost` | `GITSKIFF_HOST` not set in `.env` |

## Local HTTPS

`https://gitskiff.test` uses a certificate from [mkcert](https://github.com/FiloSottile/mkcert), a local CA trusted only on your machine. It is needed for OAuth: Claude Code refuses a non-https token endpoint unless the host is `localhost`. http on port 80 keeps working, so existing http git remotes are fine.

### Setup

1. Create and trust the local CA, once per machine. It asks for your password: the CA goes into the macOS keychain (Safari, Chrome, curl) and, if installed, Firefox.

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

3. Set `GITSKIFF_PROTOCOL=https` in `.env` and restart `bin/dev`.

The private key of the CA (`$(mkcert -CAROOT)/rootCA-key.pem`) can sign certificates for any site your machine trusts. Never share it or commit it.

### What changes with `GITSKIFF_PROTOCOL=https`

- Every URL Rails hands out is https: links, mails, webhooks, clone URLs, the OAuth issuer and endpoints, and the MCP resource `https://gitskiff.test/mcp`.
- gitskiff-mcp's `public_url` and `authorization_server` follow (rendered from `.env` on start).
- OAuth tokens are bound to the resource URL. Tokens issued under http stop working for MCP; clients sign in again.
- lfsd and ssh-gate still hand out `http://gitskiff.test` LFS hrefs (see [Other places the hostname appears](#other-places-the-hostname-appears)).

### Clients that don't read the keychain

Tools with their own CA bundle need the mkcert root CA explicitly. `$(mkcert -CAROOT)/rootCA.pem` is the file (on macOS `~/Library/Application Support/mkcert/rootCA.pem`).

| Client | Setting |
|--------|---------|
| Claude Code (and other Node-based MCP clients) | Start it with `NODE_EXTRA_CA_CERTS="$(mkcert -CAROOT)/rootCA.pem" claude`, or export the variable in your shell profile. It takes a single file: if it already points at another CA (e.g. a corporate proxy CA), concatenate both into one bundle and point it there. Register the server as `claude mcp add -s user --transport http gitskiff https://gitskiff.test/mcp` |
| git (Homebrew / OpenSSL builds) | `git config --global http."https://gitskiff.test/".sslCAInfo "$(mkcert -CAROOT)/rootCA.pem"`; scoped to this host, other remotes keep the system CAs |
| MCP integration (`bin/integration-test test/integration/mcp`) | `MCP_E2E_BASE_URL=https://gitskiff.test` and `MCP_E2E_CA_FILE=<rootCA.pem path>` in `.env` |
| Ruby / curl scripts in general | `SSL_CERT_FILE` / `--cacert` with the same file |

### Troubleshooting

| Symptom | Cause |
|---------|-------|
| Browser shows "Your connection is not private" | `mkcert -install` not run, or the certificate was issued by another machine's CA |
| Claude Code: `Refusing to send credentials to non-https token endpoint` | `GITSKIFF_PROTOCOL` not `https`, or the server was registered with an http URL |
| Claude Code / git: `unable to verify the first certificate`, `self signed certificate in certificate chain` | The client doesn't trust the mkcert CA, see the table above |
| MCP 401 right after switching to https | Token bound to the old http resource. Sign in again (`/mcp` → Authenticate) |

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

Controllers and the API use [Pundit](https://github.com/varvet/pundit) policies (`app/policies/`). See also [repo_permissions.md](repo_permissions.md).
