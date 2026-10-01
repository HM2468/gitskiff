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

## Local hostname: http://gitskiff.com

In development the app is browsed (and cloned from) at `http://gitskiff.com`, exactly like a production vhost, without a port. Nothing is published to the internet: the name resolves to your own machine and a dev nginx container on port 80 fans requests out to the local processes.

### Request path

```
browser / git client
  │  gitskiff.com → 127.0.0.1          (/etc/hosts)
  ▼
:80 / :22 / :2222 on the host          (Docker / OrbStack port publish)
  ▼
gitskiff-nginx container               (Procfile.dev "nginx", config in docker/nginx/dev/)
  ├─ /<owner>/<repo>/info/lfs/…        → host.docker.internal:3356  lfsd
  ├─ /<owner>/<repo>/info/refs,
  │  git-upload-pack, git-receive-pack → host.docker.internal:3001  http-gate
  ├─ /cable (WebSocket upgrade)        → host.docker.internal:3000  Rails / ActionCable
  ├─ /  (everything else)              → host.docker.internal:3000  Rails (puma)
  └─ stream :2222 (host :22 and :2222) → host.docker.internal:3002  ssh-gate
```

The setup lives in four places: the host's `/etc/hosts`, `Procfile.dev`, the dev nginx config, and `config/environments/development.rb`.

### 1. Host machine: `/etc/hosts`

One-time manual entry:

```
127.0.0.1       gitskiff.com
```

Add `api.gitskiff.com` to the same line if you call the API by that name; nginx already serves both.

- The browser and git clients both resolve the name here, so clone URLs and LFS hrefs work from the terminal too.
- Nothing else on the host is needed, but port 80 must be free (check with `lsof -nP -iTCP:80 -sTCP:LISTEN`; under OrbStack / Docker Desktop the owner shows as the Docker app) and Docker / OrbStack must be running.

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
  -p 80:80 -p 22:2222 -p 2222:2222 \
  -v $PWD/docker/nginx/dev/nginx.conf:/etc/nginx/nginx.conf:ro \
  -v $PWD/docker/nginx/dev/conf.d:/etc/nginx/conf.d:ro \
  -v $PWD/docker/nginx/dev/stream.d:/etc/nginx/stream.d:ro \
  -v $PWD/docker/nginx/dev/dev_proxy_params:/etc/nginx/dev_proxy_params:ro \
  nginx:alpine
```

- **`-p 80:80`**: web and git HTTP.
- **`-p 22:2222` / `-p 2222:2222`**: git SSH on both ports.
- **`--add-host`**: maps `host.docker.internal` to the host. Linux / WSL2 needs this; Docker Desktop and OrbStack provide the name natively, and the flag is harmless there.
- **Volumes**: the config is mounted read-only, so an edit only needs a restart of `bin/dev` (or `docker restart gitskiff-nginx`).

The upstream processes come from the same file: `http-gate` (:3001), `ssh-gate` (:3002), `lfs` (:3356).

### 3. nginx config: `docker/nginx/dev/`

| File | Role |
|------|------|
| `nginx.conf` | Top level: logs to stdout/stderr, `client_max_body_size 0`, includes `conf.d/*.conf` in `http {}` and `stream.d/*.conf` in `stream {}` |
| `conf.d/gitskiff.conf` | The web vhost |
| `stream.d/ssh.conf` | TCP proxy for git SSH: `listen 2222` → `host.docker.internal:3002` (ssh-gate) |
| `dev_proxy_params` | Proxy headers and buffering shared by every location |

**`conf.d/gitskiff.conf`**: `listen 80 default_server; server_name gitskiff.com api.gitskiff.com;`

- `default_server` makes it the catch-all, so `http://127.0.0.1` works too.
- Locations, most specific first:

  | Location | Upstream |
  |----------|----------|
  | `~ ^/[^/]+/[^/]+/info/lfs/` | `host.docker.internal:3356` (lfsd); body size unlimited, request buffering off, 600s timeout |
  | `~ …/info/refs$`, `~ …/git-upload-pack$`, `~ …/git-receive-pack$` | `host.docker.internal:3001` (http-gate); 300s timeout. These paths don't exist in Rails routes |
  | `= /cable` | `host.docker.internal:3000`, with `Upgrade` / `Connection "upgrade"` headers and 1h timeouts (ActionCable / Turbo Streams: inbox, delivery-page refreshes) |
  | `/` | `host.docker.internal:3000` (Rails); 120s timeout |

  Regex locations win over the `/` prefix, so normal web traffic is unaffected.
- Upstreams are static and resolved once at load through `--add-host`. Don't switch them to variables plus `resolver`: the default bridge network has no DNS at 127.0.0.11.

**`dev_proxy_params`**

- **`Host $host`**: Rails receives `Host: gitskiff.com` unchanged, which is why `config.hosts` (below) is needed.
- **`X-Real-IP`, `X-Forwarded-For`, `X-Forwarded-Proto`, `X-Request-Id`**: the TCP peer Rails logs is the Docker gateway (e.g. `192.168.215.1`), not your browser.
- **`proxy_http_version 1.1`, `proxy_buffering off`**: stream git packs straight through.
- **Larger `proxy_buffer_size` / `proxy_buffers`**: dev responses carry big headers, and the 4k default causes "upstream sent too big header" 502s.

### 4. `config/environments/development.rb`

Copied from `development.rb.example` and gitignored. Two lines make the proxied hostname acceptable to Rails:

```ruby
# Host authorization: unknown Host headers get "Blocked hosts". Ports are
# ignored, so this covers http://gitskiff.com and http://gitskiff.com:3000.
config.hosts << 'gitskiff.com'

# ActionCable checks the page origin on WebSocket upgrade; without this,
# live updates silently stop on gitskiff.com pages.
config.action_cable.allowed_request_origins = [ %r{\Ahttps?://(localhost|127\.0\.0\.1|gitskiff\.com)(:\d+)?\z} ]
```

Production gets the origins from `CABLE_ALLOWED_ORIGINS` instead (default `https://$GITSKIFF_HOST`, `config/environments/production.rb`).

### Other places the hostname appears

None of these are needed for routing, but they decide which links Rails and the gates hand out.

**`.env` `GITSKIFF_HOST=gitskiff.com`**

- Read by `config/settings.yml` as `gitskiff.host` (default `localhost`).
- With `port: 80` and `use_https: false`, `config/initializers/1_settings.rb` derives the URL `http://gitskiff.com` (no port) and `ssh_host`.
- These values feed:
  - route URL helpers (`config/routes.rb` `default_url_options`);
  - mailer links (`ApplicationMailer`);
  - webhook payload URLs (`lib/event_bus/serializers/entities/base.rb`);
  - inbox link checks;
  - clone URLs.

**`config/settings.yml` `hosts`** (dev: `localhost:3000`, `gitskiff.com:3000`)

- The app's own hosts.
- Used for CORS origins (`config/application.rb`), Markdown reference links and URL-blocker exemptions.

**`golang/git-lfs/config/lfsd.dev.ini.tmpl` `EXTERNAL_URL` and `golang/git-gate/config/ssh-gate.dev.yml.tmpl` `lfs.base_url`**

- Both hold a literal `http://gitskiff.com`; they are not derived from `GITSKIFF_HOST`.

`http://localhost:3000` still reaches Rails directly, bypassing nginx. Pages work there, but git over HTTP and LFS don't (those paths only exist in nginx), and generated links still point at `gitskiff.com`.

### Using a different hostname

Change all of these together, then restart `bin/dev`:

| Where | What |
|-------|------|
| `/etc/hosts` | the mapped name |
| `docker/nginx/dev/conf.d/gitskiff.conf` | `server_name` |
| `config/environments/development.rb` (+ `.example`) | `config.hosts`, `allowed_request_origins` |
| `.env` | `GITSKIFF_HOST` |
| `config/settings.yml` | `hosts` |
| lfsd / ssh-gate `.tmpl` files | literal `http://gitskiff.com` |

### Troubleshooting

| Symptom | Cause |
|---------|-------|
| "Blocked hosts: gitskiff.com" | `config.hosts << 'gitskiff.com'` missing from `development.rb` |
| Connection refused on `http://gitskiff.com` | nginx container not running (Docker / OrbStack down, or port 80 taken — check with `lsof -nP -iTCP:80 -sTCP:LISTEN`) |
| 502 Bad Gateway | Rails / gate on the host not up yet, or not bound to `0.0.0.0` |
| Pages load but nothing updates live | ActionCable origin rejected (`allowed_request_origins`) or the `/cable` location missing |
| Links in mail / webhooks point at `localhost` | `GITSKIFF_HOST` not set in `.env` |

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
