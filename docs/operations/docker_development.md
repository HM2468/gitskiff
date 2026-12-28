# Local development with Docker

This starts **every service in containers**: Rails/Puma/Sidekiq, Gitaly,
Git HTTP/SSH gates, LFS, MCP, nginx, PostgreSQL, Redis, MinIO, and Mailpit.
It is an alternative to [native development](development.md), not a set of
dependencies to run alongside `bin/dev` — the two modes share the Go images
(`bin/dev` runs Gitaly, the gates, LFS and MCP from the same `:dev` images,
with Rails and Sidekiq native), but their containers bind the same host ports.
Only Docker with Compose v2+ and Buildx, Git, and a shell are required;
Ruby/Go/PostgreSQL/Redis installations on the host are unnecessary. Do not
start both modes on the same ports.

## First start

Run from the repository root:

```bash
docker/build-dev.sh
docker/compose.sh dev up -d
docker/compose.sh dev ps
docker/compose.sh dev logs -f rails
```

Add these local names to the host's hosts file:

```text
127.0.0.1 gitskiff.test storage.gitskiff.test
```

Open **http://gitskiff.test**. The default container development setup uses
HTTP, so it does not require mkcert or local certificate installation. This
differs from `bin/dev`'s HTTPS setup. OAuth clients that require HTTPS for
non-localhost names need an HTTPS ingress and matching site/origin settings;
the default HTTP setup is not sufficient for those clients.

The Rails entrypoint applies migrations and install seeds when the operator
starts the stack. This is existing container behavior, not a separate manual
host dependency. Agents must not start the stack automatically as a validation
step. Empty databases get the seeded super admin `demo-admin` / `gitskiff123`;
change the password at first sign-in. MinIO buckets and image/avatar read
policies are created by the idempotent `minio-setup` container before
Rails/LFS start.

The images contain the complete application and compiled assets, using the
packaged Rails production runtime in both container modes. `compose.dev.yml`
means a local deployment with bundled infrastructure and development defaults;
it does not enable Rails source reloading. For source edits, rebuild the images
and recreate services, or use `bin/dev` for the faster source-development loop
(Rails reloads there; Go changes still need `bin/dev-go build <service>`).

## Local endpoints

| Purpose | Endpoint |
| --- | --- |
| Web/API/Git HTTP | `http://gitskiff.test` |
| Git SSH | `ssh://git@gitskiff.test:2222/owner/repo.git` |
| MCP | `http://gitskiff.test/mcp` (client HTTPS restrictions apply) |
| Mailpit | `http://localhost:8025`; application SMTP uses `mailpit:1025` |
| MinIO API | `http://storage.gitskiff.test:9000` |
| MinIO console | `http://localhost:9001` |

Published ports bind to host loopback. PostgreSQL, Redis, Rails, and the Go
backends have no direct host ports; use `docker/compose.sh dev exec` when
needed. `storage.gitskiff.test` is also a Docker network alias for MinIO, so
object URLs work from containers and host clients without leaking an internal
`minio` hostname. MinIO's default local credentials are `minioadmin` /
`gitskiff-dev-storage`; they are for this isolated local stack only.

The SSH mapping is 2222 to avoid taking the host's port 22. The dev overlay
also sets `GITSKIFF_SSH_PORT=2222`, so application clone URLs advertise that
port. If customizing the mapping, update the advertised setting too.

## Files, data, and settings

- `docker/compose.yml` holds shared application definitions.
- `docker/compose.dev.yml` adds **all** local infrastructure and settings;
  it never loads the customer `docker/config.yml`.
- `docker/compose.sh dev` loads only an optional `docker/.env.dev`, never
  the root `.env` or production `docker/.env`.
- Without `.env.dev`, data defaults to `<checkout>/tmp/docker-dev`. It is
  disposable development data and can be removed by cleaning ignored files.
  Set an absolute `DATA_DIR` outside the checkout to keep it longer.
- Optional `.env.dev` keys are `DATA_DIR` (required if that file exists),
  `DB_PASSWORD`, and `S3_SECRET_KEY`. Do not reuse production data or credentials.
- The Compose project is `gitskiff-dev`; native development is managed
  separately by `bin/dev`, whose Go containers are `gitskiff-dev-<service>`
  (compose's are `gitskiff-dev-<service>-1`). Both modes bind the same host
  ports: stop the other mode before switching.

Dev builds use the `:dev` image tags and allow a dirty working tree; they
never update release tags or any `.env` file. All toolchains run in Docker
build stages. First builds download dependencies and take longer; later
builds reuse Docker's cache. `bin/dev-go build [service...]` builds the four
Go images (`gitaly`, `git-gate`, `lfsd`, `mcp`) with the same bake
invocation, one at a time or all together — what `bin/dev` needs before its
first start.

## Common operations

```bash
# Rebuild after source changes, then recreate services whose images changed.
docker/build-dev.sh
docker/compose.sh dev up -d

# Open a Rails console or PostgreSQL shell without installing host tools.
docker/compose.sh dev exec rails bin/rails console
docker/compose.sh dev exec postgres18 psql -U postgres -d gitskiff_dev

# Stop containers; bind-mounted databases/repositories/secrets remain.
docker/compose.sh dev down
```

To reset local state, stop the stack, remove only its chosen development
`DATA_DIR` and its assets volume, then start again. Never point Docker dev
at an existing customer installation's data directory.

## Optional Jenkins CI stack

`docker/compose.sh dev --ci up -d` adds a Jenkins controller, build agent,
Docker-in-Docker daemon and local Registry to this stack; plain
`docker/compose.sh dev` never starts them. The dev `gateway` carries the
network alias `gitskiff.test`, so those containers reach Gitskiff at the
same URL as the host. Next to native `bin/dev`, use the standalone
`docker/compose.sh ci` instead ([development.md](development.md#optional-jenkins-ci)).

```bash
docker/build-ci.sh                  # build gitskiff/ci, gitskiff/jenkins, gitskiff/jenkins-agent
docker/compose.sh dev --ci up -d    # dev stack + Jenkins stack
docker/build-ci.sh --push           # publish the check image to the stack's registry
```

Jenkins settings share the optional `docker/.env.dev` with this stack:
`JENKINS_ADMIN_PASSWORD` (default `gitskiff-dev-jenkins`). The checkout
account, token and repository are seeded, not configured
([jenkins_ci.md](jenkins_ci.md#seeding)). Only `bin/dev --ci` seeds on its
own; here Rails runs in a container, so seed there and copy the files to the
host directory `jenkins-init` reads, then recreate `jenkins`:

```bash
docker/compose.sh dev --ci exec rails bin/rails ci:seed
docker/compose.sh dev --ci cp rails:/home/git/gitskiff/tmp/jenkins_seed/. tmp/jenkins_seed/
docker/compose.sh dev --ci up -d jenkins
```

| Purpose | Endpoint |
| --- | --- |
| Jenkins UI | `http://localhost:8080` (`admin`) |
| Jenkins from Gitskiff (Team Settings `base_url`) | `http://jenkins:8080` |
| Registry from the host / from builds | `127.0.0.1:5001` / `registry.gitskiff.test:5001` |

Keep using `--ci` on every command for this combined project (`ps`, `logs`,
`down`); without it, Compose does not know the Jenkins services. To stop
only Jenkins, run `docker/compose.sh dev --ci stop jenkins jenkins-agent docker registry`.
Daily usage and troubleshooting: [jenkins_ci.md](jenkins_ci.md#daily-usage).

## Customer deployment

Use `docker/compose.sh prod`, customer DNS/TLS, and `docker/config.yml` for
customer instances. Production has no Mailpit, PostgreSQL, Redis, or MinIO
service by default; optional infrastructure requires a separate file. See
[deployment.md](deployment.md#compose).
