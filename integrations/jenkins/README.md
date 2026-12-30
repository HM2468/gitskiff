# Jenkins

This document covers the two things around Jenkins: the optional local Jenkins
stack (its files are in `docker/`) and the [Shared Library](#shared-library) in
`shared-library/`, which connected Jenkins pipelines report through.

The local stack runs Gitskiff's own checks and the CI/CD end-to-end acceptance
flow ([cicd_design.md](../../docs/design/cicd_design.md)).
It is **opt-in**: the default dev and prod stacks never start it, and
nothing in Gitskiff depends on it. Gitskiff is the hosting side of CI/CD
(triggers, results and merge gates); Jenkins only executes. Customer
deployments connect their own Jenkins instead (see
[Customer deployments](#customer-deployments)).

Current scope: Gitskiff triggers the `gitskiff` job for each pull request of
the seeded repository (CI/CD job `ci`), the root `Jenkinsfile` runs the
requested checks and reports each one back through the Gitskiff Shared
Library, and the results appear on the PR checks tab and gate its merge
(see [Gitskiff checks](#gitskiff-checks)). Builds started by hand run every
check and report nothing. There is no other CI config (no GitHub Actions /
GitLab CI), and the root `Jenkinsfile` is owned by CODEOWNERS.

The stack needs Docker (OrbStack or Docker Desktop); give its VM at least
4 CPUs and 8 GB of memory. Image versions are listed under
[Components and image versions](#components-and-image-versions).

## Quick start

```bash
# Once: build the images, start the stack, publish the check image.
docker/build-ci.sh
docker/compose.sh dev --ci up -d     # container dev stack; or: docker/compose.sh ci up -d next to bin/dev
docker/build-ci.sh --push

# Seed the checkout account, token and repository binding (bin/dev --ci does
# this itself; see "Seeding" below), then recreate jenkins to pick them up:
bin/rails ci:seed
docker/compose.sh dev --ci up -d jenkins
```

Then open **http://localhost:8080** (`admin` / `gitskiff-dev-jenkins`),
choose **gitskiff → Build with Parameters** and start a build. Details on
each step follow in [First start](#first-start) and [Daily usage](#daily-usage).

## Components and image versions

```text
host (macOS: the Linux VM of Docker Desktop / OrbStack)
 └── host Docker daemon
       ├── jenkins-init    one-shot: directory ownership + agent SSH key pair
       ├── jenkins         controller: UI, jobs, logs; 0 executors   127.0.0.1:8080
       ├── jenkins-agent   SSH build agent "docker-agent" (label docker), docker CLI only
       ├── docker          Docker-in-Docker daemon used by every build (TLS :2376)
       │     └── per build: gitskiff/ci check container (--network host)
       │                    + postgres:18 / redis sidecars + Procfile.test's MinIO
       └── registry        Distribution registry, registry.gitskiff.test:5001  127.0.0.1:5001
```

| Service | Image | Notes |
| --- | --- | --- |
| `jenkins-init` | `gitskiff/jenkins-agent:dev` | Runs `docker/jenkins/init.sh` as root, no network; keeps existing keys |
| `jenkins` | `gitskiff/jenkins:dev` (`jenkins/jenkins:2.580.1-lts-jdk21` + `docker/jenkins/plugins.txt`) | Configured on every start by JCasC (`docker/jenkins/casc.yaml`); setup wizard disabled |
| `jenkins-agent` | `gitskiff/jenkins-agent:dev` (`jenkins/ssh-agent:9.3.1-jdk21` + static docker CLI) | Debian trixie, uid 1000 `jenkins`; no Ruby/Go toolchain |
| `docker` | `docker:28-dind` | `privileged`; own image store and caches; trusts the HTTP registry |
| `registry` | `registry:3.1.2` | Stores `gitskiff/ci` now; application images in the later CD slice |

### Sidecars and Docker access

Sidecars (PostgreSQL, Redis, MinIO) are **sibling containers** on the same
Docker daemon as the check container, not containers nested inside it and
not services installed on the host. Jenkins starts them with
`docker.image(...).withRun` and removes them when the stage ends, so every
build gets empty databases.

That daemon is the stack's own `docker` service (Docker-in-Docker), not the
host daemon: no service mounts `/var/run/docker.sock`, so a build cannot
see or control the host's containers, and the default dev stack is
untouched. Only the `docker` service is privileged.

Two details make the Jenkinsfile work against a separate daemon:

- **Shared workspace path.** `jenkins_agent_work` is mounted at
  `/home/jenkins/agent` in both `jenkins-agent` and `docker`, so the
  workspace bind mounts that `docker.image(...).inside` adds resolve on the
  DinD daemon's filesystem.
- **Host network of the DinD daemon.** Check containers run with
  `--network host`, i.e. in the `docker` service's network namespace.
  Ports that sidecars and `Procfile.test` publish on `127.0.0.1` there are
  reachable from the check container (Procfile.test hardcodes
  `MINIO_ENDPOINT=http://127.0.0.1:9100`), and compose names such as
  `docker`, `gitskiff.test` and `registry.gitskiff.test` resolve. Because
  those ports are fixed, `docker-agent` has a single executor and the job
  disables concurrent builds.

### What runs where in the `test` stage

`bin/test` runs **inside the check container** and starts
`Procfile.test` with foreman there:

| Procfile.test process | Runs as | Listens on |
| --- | --- | --- |
| `internal-api-stub`, `gitaly`, `http-gate`, `ssh-gate`, `lfsd`, `test` | Processes in the check container, built from the checked-out source | `127.0.0.1:9995`–`9999` and the ssh-gate port |
| `nginx` | `docker run --rm --name gitskiff-test-nginx` from the check container (`bin/integration-nginx`, `host` network on DinD): the production gateway config in front of the gates | `127.0.0.1:9993` / `9992` |
| `minio` | `docker run --rm --name gitskiff-test-minio` from the check container, i.e. a sibling container on the DinD daemon | `127.0.0.1:9100` / `9101` |
| PostgreSQL 18, Redis (not in Procfile.test) | `withRun` sidecars on the DinD daemon | `127.0.0.1:5432` / `6379` |

The git, LFS and SSH cases enter through that nginx, exactly as in a local
run; in-process Web/API cases call the app directly.

All of these share the `docker` service's network namespace, and every
container lives in the DinD daemon's own container list. Nothing is
published to the host, so there is no conflict with what already runs
there: `bin/dev`'s nginx (80/443/22/2222) and MinIO (9000/9001), the
container dev stack, or a local `bin/test` using the same
`127.0.0.1:9100` and the same container name on the host daemon.

## Two ways to enable it

| Command | Use with | Gitskiff URL inside the stack |
| --- | --- | --- |
| `docker/compose.sh dev --ci up -d` | Full container dev stack ([docker_development.md](../../docs/operations/docker_development.md)) | `gitskiff.test` = network alias of the dev `gateway` |
| `docker/compose.sh ci up -d`, or `bin/dev --ci` (runs it with the dev stack and stops it with `bin/dev`) | Native `bin/dev` ([development.md](../../docs/operations/development.md)) | `gitskiff.test` = `host-gateway` (`docker/compose.ci.native.yml`) |

`--ci` is rejected for `prod`. The standalone mode is its own Compose
project (`gitskiff-ci`); the overlay joins `gitskiff-dev`. Neither starts
the other's services.

### How Jenkins reaches `gitskiff.test`

Two containers clone from Gitskiff over Git HTTP: the controller (it reads
the `Jenkinsfile` with a full checkout of `GIT_REF`) and `jenkins-agent`
(the workspace checkout). Check containers only use the workspace. The host's
`/etc/hosts` entry does not apply inside containers, so each mode maps the
name itself:

- **`dev --ci`**: `gitskiff.test` is a network alias of the dev `gateway`;
  requests go container to container on the Compose network, to its port 80.
- **Standalone `ci`**: `compose.ci.native.yml` adds
  `gitskiff.test:host-gateway` to the hosts file of `jenkins`,
  `jenkins-agent` and `docker`. `bin/dev`'s nginx is itself a container that
  publishes port 80 on all host interfaces (`Procfile.dev`), so the
  host-gateway address reaches it on Docker Desktop, OrbStack and Linux.
  nginx forwards Git HTTP to the gate as usual.

Use an `http://` repository URL. Even with `bin/dev`'s optional HTTPS, the
containers do not trust the mkcert CA, and port 80 keeps serving HTTP.
Clone over SSH is not configured.

## Images: who pulls what, from where

Two Docker daemons are involved, and they do not share images: the **host
daemon** (Docker Desktop / OrbStack / Docker Engine) runs the stack's
containers, and the stack's own **DinD daemon** (`docker` service) runs every
build. An image on the host is invisible to the builds until it is put into
the stack's registry.

| Image | Used by | Comes from | When |
| --- | --- | --- | --- |
| `gitskiff/jenkins:dev`, `gitskiff/jenkins-agent:dev` | host daemon (the `jenkins`, `jenkins-agent`, `jenkins-init` containers) | built locally by `docker/build-ci.sh`; never pulled (nothing publishes them) | once, and after changing `Dockerfile.jenkins` / `plugins.txt` |
| their bases `jenkins/jenkins:2.580.1-lts-jdk21`, `jenkins/ssh-agent:9.3.1-jdk21`, `docker:28-cli` | `docker/build-ci.sh` | Docker Hub, pulled by the build | at build time |
| `docker:28-dind`, `registry:3.1.2` | host daemon | Docker Hub, pulled by Compose | first `up` |
| `gitskiff/ci:dev` (the check image, `CI_IMAGE`) | DinD daemon (every check container) | built on the host by `docker/build-ci.sh`, pushed by `docker/build-ci.sh --push` to `127.0.0.1:5001`; DinD pulls it as `registry.gitskiff.test:5001/gitskiff/ci:dev` | the `prepare` stage pulls it on every build, so a new push takes effect on the next build |
| `postgres:18-alpine`, `redis:alpine` (sidecars), `minio/minio`, `nginx:alpine` (Procfile.test) | DinD daemon | Docker Hub, pulled by DinD | first build that needs them; cached in the `jenkins_docker_data` volume afterwards |

Both addresses of the registry point at the same `registry` service: the
host pushes through its published port `127.0.0.1:5001` (loopback registries
need no `insecure-registries` entry on the host daemon), and DinD pulls
through the compose name `registry.gitskiff.test:5001`, which it trusts as
an HTTP registry (`--insecure-registry` in `compose.ci.yml`).

### Pull commands

Everything the stack downloads, for a first setup, a slow network or an
offline machine prepared in advance. Compose and the builds pull these on
their own when missing, so running the commands is optional; they only make
the first start predictable. Keep the list in step when a tag changes in the
files named below.

On the host (the stack's containers and the image builds):

```bash
# docker/Dockerfile.jenkins: controller and agent bases, static docker CLI
docker pull jenkins/jenkins:2.580.1-lts-jdk21
docker pull jenkins/ssh-agent:9.3.1-jdk21
docker pull docker:28-cli
# docker/compose.ci.yml: build daemon and image registry
docker pull docker:28-dind
docker pull registry:3.1.2
# docker/Dockerfile.ci and Dockerfile.go-base: the check image
docker pull ruby:4.0.10-slim-trixie
docker pull debian:trixie-slim
```

Then build the two Jenkins images and the check image, which are not
published anywhere (`docker/build-ci.sh`, see [First start](#first-start)).

Inside the DinD daemon (the images the builds start), with the stack
running; use `dev --ci` instead of `ci` for the combined stack:

```bash
# Jenkinsfile sidecars of the test stage
docker/compose.sh ci exec docker docker pull postgres:18-alpine
docker/compose.sh ci exec docker docker pull redis:alpine
# Procfile.test containers: throwaway MinIO, integration nginx
docker/compose.sh ci exec docker docker pull minio/minio
docker/compose.sh ci exec docker docker pull nginx:alpine
```

These land in the `jenkins_docker_data` volume and stay there across
restarts. `redis:alpine`, `minio/minio` and `nginx:alpine` are floating
tags, as in `Procfile.test` and the Jenkinsfile: pull again to pick up a
newer release. The check image `gitskiff/ci:dev` is not pulled from Docker
Hub; it reaches DinD through the stack's registry (next section).

### Getting the check image into the builds

```bash
docker/build-ci.sh            # build gitskiff/ci:dev (and the Jenkins images) on the host
docker/build-ci.sh --push     # copy it into the stack's registry; registry must be running
```

Run the push again after every change to `docker/Dockerfile.ci` or
`Gemfile.lock`. To check what the builds will get:

```bash
curl -s http://127.0.0.1:5001/v2/gitskiff/ci/tags/list                         # what the registry holds
docker/compose.sh ci exec docker docker image ls registry.gitskiff.test:5001/gitskiff/ci   # what DinD has pulled
```

Replace `ci` with `dev --ci` in these commands for the combined stack.

Without the registry (for example while debugging the stack), the image can
be copied into DinD directly; the next pull in `prepare` then fails unless
the registry has it too, so this is a one-off:

```bash
docker save gitskiff/ci:dev | docker/compose.sh ci exec -T docker docker load
docker/compose.sh ci exec docker docker tag gitskiff/ci:dev registry.gitskiff.test:5001/gitskiff/ci:dev
```

### Docker Hub access from DinD

DinD pulls the sidecar and Procfile.test images from Docker Hub itself, with
no credentials of the host. If anonymous pulls hit Docker Hub's rate limit
or the network blocks it:

- log DinD in once: `docker/compose.sh ci exec docker docker login`
  (stored in the container, so repeat after recreating `docker`);
- or point DinD at a mirror by adding `--registry-mirror=https://<mirror>`
  to the `docker` service's `command` in `docker/compose.ci.yml`;
- or push the images it needs into the stack's registry and change the
  image names in the Jenkinsfile accordingly.

Images DinD has pulled stay in `jenkins_docker_data` until that volume is
removed, so this matters mostly for the first builds.

## First start

Never start the stack automatically as a validation step; the operator
starts it. From the repository root:

```bash
# 1. Build gitskiff/ci, gitskiff/jenkins and gitskiff/jenkins-agent (:dev).
docker/build-ci.sh

# 2. Start the stack (pick one mode, see above).
docker/compose.sh dev --ci up -d          # or: docker/compose.sh ci up -d

# 3. Copy the check image into the stack's registry, where DinD pulls it from.
#    Repeat after every Dockerfile.ci / Gemfile.lock change.
docker/build-ci.sh --push
```

Open **http://localhost:8080** and sign in as `admin` with
`JENKINS_ADMIN_PASSWORD` (default `gitskiff-dev-jenkins`). The node
`docker-agent` connects on its own; the seeded job is `gitskiff`.

Before the first build, the checkout account, token and repository have to be
seeded ([Seeding](#seeding)).

### With `bin/dev`

With the native setup working (`bin/dev` serves `http://gitskiff.test`):

```bash
docker/build-ci.sh           # once: build the images
bin/dev --ci                 # dev stack + Jenkins (Procfile.dev "jenkins", bin/dev-jenkins)
docker/build-ci.sh --push    # once Jenkins is up: publish the check image
```

Every `bin/dev --ci` start seeds on its own. Repeat the push after changing
`docker/Dockerfile.ci` or `Gemfile.lock`. Ctrl+C in the `bin/dev` terminal stops
Jenkins too. Without the images the `jenkins` process only prints a hint and
stays idle, so a missing build never takes the dev stack down. Data lives in
`tmp/docker-ci`.

This runs the standalone stack (Compose project `gitskiff-ci`), so use
`docker/compose.sh ci ...` for its commands. Check checkout access once the
stack is up:

```bash
docker/compose.sh ci exec -u jenkins jenkins-agent git ls-remote http://gitskiff.test/<owner>/<repo>.git
```

### Where to find each component

Commands use the `ci` mode; use `dev --ci` for the combined stack.

| Component | Access |
| --- | --- |
| Jenkins UI | `http://localhost:8080`, user `admin`, password `JENKINS_ADMIN_PASSWORD`; builds: **gitskiff → Build with Parameters** |
| Jenkins from Gitskiff (Team Settings `base_url`) | `http://localhost:8080` from native `bin/dev`, `http://jenkins:8080` from the container dev stack |
| Build agent `jenkins-agent` | no host port; **Manage Jenkins → Nodes → docker-agent**, or `docker/compose.sh ci exec -u jenkins jenkins-agent bash` |
| Build daemon (DinD) | no host port; `docker/compose.sh ci exec docker docker ps` |
| Image registry | `127.0.0.1:5001` from the host, `registry.gitskiff.test:5001` from builds; contents: `curl -s http://127.0.0.1:5001/v2/_catalog` |
| Stack logs | `tmp/jenkins_logs/compose.log` (`bin/dev --ci`); one service: `docker/compose.sh ci logs -f jenkins` |
| Container status | `docker/compose.sh ci ps` |

## Settings

Optional keys. Where they go depends on how the stack is started:

| Started with | Settings file |
| --- | --- |
| `bin/dev --ci` | the root `.env` (template: the Jenkins section of `.env.example.dev`; foreman exports it to the `jenkins` process, and shell variables win over Compose's env file) |
| `docker/compose.sh ci up -d` | `docker/.env.ci` (git-ignored; template `docker/.env.ci.example`) |
| `docker/compose.sh dev --ci up -d` | `docker/.env.dev` (git-ignored) |

`docker/.env` is the production deployment's file and is never read by the
Jenkins stack. Without a `docker/.env.*` file, data lives in `tmp/docker-dev` or
`tmp/docker-ci`. If such a file exists it must set `DATA_DIR`.

| Key | Default | Purpose |
| --- | --- | --- |
| `JENKINS_ADMIN_PASSWORD` | `gitskiff-dev-jenkins` | Password of the Jenkins `admin` user |
| `CI_SEED_REPO` | `demo-team/gitskiff` | Team repo `bin/rails ci:seed` gives the CI/CD job `ci` |

The checkout account, its token and the repository URL are not settings:
`bin/rails ci:seed` creates them (next section).

## Seeding

`bin/rails ci:seed` (`lib/tasks/ci_seed.rake`) configures both sides from one
place, the Gitskiff development database. `bin/dev --ci` runs it on every
start before Jenkins starts; plain `bin/dev` never runs it. It is idempotent: each step
looks its record up first and only creates or repairs what is missing, so a
second run changes nothing (`nothing to change`).

| Side | What `ci:seed` ensures | Repaired on rerun |
| --- | --- | --- |
| Gitskiff | User `jenkins-ci` and its avatar: created by the install seeds (`db/seeds/005_ci_bot_user.rb`, avatar `db/seeds/demo/avatars/demo-jenkins.jpeg` — the Jenkins artwork shared with the demo user); `ci:seed` only fills in what an older database lacks | Created if missing; a blank avatar is set |
| Gitskiff | Its membership in the team of `CI_SEED_REPO`, role member (repo Viewer; contractors have no repository access) | Re-added if removed, unlocked if locked; the contractor membership an older `ci:seed` created is moved to member; any other changed role is kept |
| Gitskiff | A `repo:read` personal access token | Replaced when the stored one no longer authenticates (revoked, seed dir deleted); the old one is deleted |
| Gitskiff | The team's Jenkins integration in Team Settings → CI/CD, `base_url` `http://localhost:8080`, a generated trigger `signing_secret`, bot user `jenkins-ci` | Found by its bot user, so a rename in the UI is kept; enabled state is kept too |
| Gitskiff | The CI/CD job `ci` of `CI_SEED_REPO` (Repository settings → CI/CD jobs): trigger path `/generic-webhook-trigger/invoke?token=gitskiff-ci`, checks `lint`, `i18n`, `api-docs`, `go-test`, `test` (the root `Jenkinsfile` stages), triggered by pull requests. Other jobs of the integration are removed (disabled when they have check history). The default repo `demo-team/gitskiff` is created empty by the demo seeds (`db/seeds/demo/06_gitskiff_repo.rb`, after Puma boots); push to it before the first build | Moved when `CI_SEED_REPO` changes |
| Gitskiff | The Jenkins host of `JENKINS_URL` in the `cicd.allowed_hosts` system setting (`/admin/system_settings`): Jenkins is on a loopback / private address, which outbound triggers only reach when listed | Appended when missing; other entries are kept |
| Gitskiff | Once, the branch protection policy `CI checks (bin/dev --ci)` on the default branch of `CI_SEED_REPO`: required checks `ci/lint`, `ci/i18n`, `ci/test`, code owner review, push and merge for developers, no approvals | Created only when missing; edits in the UI are kept |
| Jenkins | `tmp/jenkins_seed/`: `git_username`, `git_token`, `repo_url` (`http://gitskiff.test/<repo>.git`), `signing_secret` (the integration's, the `gitskiff-signing-secret` credential of the Generic Webhook Trigger HMAC check) | Rewritten only on change |

`jenkins-init` copies those files into `${DATA_DIR}/jenkins/seed`, owned by
the jenkins user; JCasC reads them for the `gitskiff-git` and
`gitskiff-signing-secret` credentials, the job's repository and the
`gitskiff` library (`docker/jenkins/casc.yaml`). Without a seed run they are
empty: anonymous checkout, no repository, and every trigger fails the HMAC
check.

Logs: `tmp/jenkins_logs/seed.log`. A failed `ci:seed` (team or repo missing,
database not migrated) leaves the `jenkins` process idle with a hint instead
of stopping `bin/dev`. Run it by hand for the stacks `bin/dev` does not start,
then recreate `jenkins`:

```bash
CI_SEED_REPO=<team>/<repo> bin/rails ci:seed
docker/compose.sh ci up -d jenkins           # or: dev --ci up -d jenkins
```

In the container dev stack Rails runs in a container: seed there and copy the
files to the host directory `jenkins-init` reads, then recreate `jenkins`:

```bash
docker/compose.sh dev --ci exec rails bin/rails ci:seed
docker/compose.sh dev --ci cp rails:/home/git/gitskiff/tmp/jenkins_seed/. tmp/jenkins_seed/
docker/compose.sh dev --ci up -d jenkins
```

The seed writes only to the development database and never touches other
accounts. To undo it, delete the `jenkins-ci` user and the integration in
Team Settings, and remove `tmp/jenkins_seed`.

JCasC re-applies `docker/jenkins/casc.yaml` on every controller start, so
users, credentials, the agent node and the `gitskiff` job edited in the UI
are reset. Change the file or the keys above and run
`docker/compose.sh <mode> up -d jenkins` instead. Jobs you create
yourself in the UI are kept in `JENKINS_HOME`.

To point another Gitskiff Jenkins integration (Team Settings → CI/CD) at this
instance, use `base_url` `http://jenkins:8080` from the container dev stack
or `http://localhost:8080` from native `bin/dev`, the seeded signing secret
(`tmp/jenkins_seed/signing_secret`) and a job with trigger path
`/generic-webhook-trigger/invoke?token=gitskiff-ci`, and allow the host in
`cicd.allowed_hosts`.

## The `gitskiff` job

Defined by the root `Jenkinsfile`; parameters come from the seeded job:

| Parameter | Default | Meaning |
| --- | --- | --- |
| `GIT_REF` | `main` | Branch or commit to check out; a Gitskiff trigger sets the payload's `head_sha` |
| `COMMIT_SHA` | empty | Exact commit; validated as hex, then checked out detached; a Gitskiff trigger sets `head_sha` |
| `RUN_INTEGRATION` | `true` | Run the slow `test` stage |
| `CI_IMAGE` | `registry.gitskiff.test:5001/gitskiff/ci:dev` | Image every check runs in |

| Stage | Command | Sidecars |
| --- | --- | --- |
| `prepare` | pull `CI_IMAGE`, `bundle install` | — |
| `lint` | `bin/lint ruby erb js schema` | — |
| `i18n` | `bin/lint i18n` | — |
| `api-docs` | `bin/rails api:docs:check` | — |
| `go-test` | `bin/lint go`, then `make test` in `golang/git-gate` and `golang/git-lfs` | — |
| `test` | build gitaly + git-hook, then `bin/test` | PostgreSQL 18, Redis; MinIO from `Procfile.test` |

Every check stage is one Gitskiff check (`gitskiff.check('<stage>')`): it
runs only when the trigger requested it, reports its result, and catches its
own failure, so the build shows each check's result separately and later
checks still run. `checkout` reports the pipeline as running and `post`
reports its end. The `test` stage archives
`tmp/integration_logs/` and the per-service integration logs. Gems and Go
build output persist in the DinD volume `gitskiff-ci-cache` (mounted at
`/cache`); the first build compiles Gitaly and is slow. Give the Docker VM
at least 4 CPUs and 8 GB of memory.

## Daily usage

Commands below use the `dev --ci` mode; replace `dev --ci` with `ci` for
the standalone stack.

| Task | How |
| --- | --- |
| Check a branch head | **gitskiff → Build with Parameters**, set `GIT_REF`, leave `COMMIT_SHA` empty |
| Check an exact commit (e.g. a PR head) | Set `GIT_REF` to the PR's source branch and `COMMIT_SHA` to its head commit; the build description shows the checked SHA |
| Fast feedback only | Untick `RUN_INTEGRATION`: lint, i18n, api-docs and go-test finish in minutes |
| Read results | The stage view shows one stage per check; a red stage is a failed check, and the build log has its output |
| Integration logs | **Build → Artifacts**: `tmp/integration_logs/` (per lane) and `tmp/integration_*_logs/` (gitaly, gates, lfsd) |
| After changing `Dockerfile.ci` or `Gemfile.lock` | `docker/build-ci.sh --push`; the next build pulls the new image (`prepare` stage) |
| After changing `casc.yaml` or the env file | `docker/compose.sh dev --ci up -d jenkins` (JCasC re-applies on start) |
| After changing `plugins.txt` or `Dockerfile.jenkins` | `docker/build-ci.sh`, then `docker/compose.sh dev --ci up -d` |
| Pipeline changes | Edit the root `Jenkinsfile` and push it to the branch you build; the job reads it from `GIT_REF` |
| Status and logs | `docker/compose.sh dev --ci ps`, `docker/compose.sh dev --ci logs -f jenkins` |
| Shell in the build daemon | `docker/compose.sh dev --ci exec docker docker ps` |
| Stop / start | `docker/compose.sh dev --ci stop jenkins jenkins-agent docker registry`, then `docker/compose.sh dev --ci up -d` |

Configured jobs trigger builds on PR events or branch pushes according to their
event and branch filters. The seeded local job uses PR events. Manual builds
remain available; see [Gitskiff checks](#gitskiff-checks).

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `docker-agent` stays offline | Check `docker/compose.sh dev --ci logs jenkins-agent`; the key pair in `${DATA_DIR}/jenkins/agent-keys` must exist (`jenkins-init` creates it). Use **Manage Jenkins → Nodes → docker-agent → Log** for the SSH error |
| Checkout fails with 401/403 | The seeded token or membership is gone: rerun `bin/rails ci:seed` (or restart `bin/dev --ci`) and recreate `jenkins`; `tmp/jenkins_logs/seed.log` shows what it repaired |
| Checkout cannot resolve `gitskiff.test` | `dev --ci`: the dev `gateway` must be running. Standalone: `bin/dev` (its nginx container) must be running. Check with `docker/compose.sh ci exec -u jenkins jenkins-agent git ls-remote http://gitskiff.test/<owner>/<repo>.git` ([How Jenkins reaches gitskiff.test](#how-jenkins-reaches-gitskifftest)) |
| `prepare` cannot pull `registry.gitskiff.test:5001/gitskiff/ci:dev` | The image was never pushed: run `docker/build-ci.sh --push` while `registry` is running ([Images](#images-who-pulls-what-from-where)) |
| A sidecar or `minio/minio` pull fails with `toomanyrequests` | Docker Hub rate limit on DinD's anonymous pulls: log DinD in or configure a mirror ([Docker Hub access from DinD](#docker-hub-access-from-dind)) |
| `build-ci.sh --push` cannot connect to `127.0.0.1:5001` | Start `registry` first; something else may own port 5001 on the host |
| `test` fails with "port is already allocated" or "name already in use" | A container from an aborted build survived on the DinD daemon. The stage removes leftover `gitskiff-test-minio` / `gitskiff-test-nginx` containers itself; for others run `docker/compose.sh dev --ci exec docker docker ps -a` and remove them |
| First `test` stage is very slow | Expected: it compiles Gitaly and installs gems into `gitskiff-ci-cache`; later builds reuse them |
| `checkout` fails on `COMMIT_SHA` | The commit must be reachable from `GIT_REF`, given as 7–40 lowercase hex characters |

## Data and reset

| Data | Location |
| --- | --- |
| `JENKINS_HOME` (jobs, build history) | `${DATA_DIR}/jenkins/home` |
| Agent SSH key pair | `${DATA_DIR}/jenkins/agent-keys` |
| Registry blobs | `${DATA_DIR}/registry` |
| DinD images, `gitskiff-ci-cache`, sidecar images | named volume `jenkins_docker_data` |
| Shared workspaces | named volume `jenkins_agent_work` |
| DinD TLS certificates | named volume `jenkins_docker_certs` (regenerated if removed) |

DinD storage is a named volume because overlayfs needs a native Linux
filesystem, not a macOS bind mount. To reset, stop the stack, remove the
directories above and the stack's volumes (`docker volume ls` shows them
with the `gitskiff-dev_` or `gitskiff-ci_` prefix). Removing
`jenkins_docker_data` discards all build caches.

Stop the stack without touching the rest of the dev stack:

```bash
docker/compose.sh dev --ci stop jenkins jenkins-agent docker registry
docker/compose.sh ci down        # standalone mode
```

## Security

This stack is for a trusted local machine only:

- The `docker` service is privileged; anything a build runs can control
  that daemon. Never build untrusted pull requests on it.
- The registry is plain HTTP without authentication, published on host
  loopback only. Customer setups must use authenticated HTTPS registries.
- The agent's SSH host key is not verified (`nonVerifyingKeyVerificationStrategy`);
  the connection stays on the compose network.
- Credentials come from the env file, never from committed files.

## Shared Library

`shared-library/vars/gitskiff.groovy` reports the results of one Gitskiff
trigger from a Jenkinsfile: the pipeline and each check Gitskiff asked for
(`run.checks` of the `check_run.requested` payload) are sent to the run's
callback URL. Design: [cicd_design.md](../../docs/design/cicd_design.md)
sections 7, 8, 11 and 12.1. The local stack has it configured already; the
setup below is for any other Jenkins.

### Setup in Jenkins

- Plugins: Pipeline (Groovy libraries) and Generic Webhook Trigger. Nothing else: callbacks use the JDK HTTP client.
- **Global Pipeline Library** `gitskiff`, retrieved from the repository's **target branch** with library path
  `integrations/jenkins/shared-library/`, **"Allow default version to be overridden" off**, not implicit.
  It must be a global (trusted) library: it parses the payload and calls back from the controller.
- **Generic Webhook Trigger** on the pipeline: token selecting the job (the Gitskiff job's trigger path
  `/generic-webhook-trigger/invoke?token=<token>`), variable `GITSKIFF_PAYLOAD` = JSONPath `$`, job parameters
  filled from `$.head_sha` to check out that commit, a filter on `$.event` = `check_run.requested` so pings build
  nothing, and `printPostContent` / `printContributedVariables` **off** (the payload holds the callback token).
- **Whitelist** (Manage Jenkins → System → Generic Webhook Trigger): HMAC on, header `X-Gitskiff-Signature`,
  algorithm `HmacSHA256`, a Secret text credential holding the integration's `signing_secret`. Forged triggers are
  then refused before a build is queued.

`docker/jenkins/casc.yaml` configures all of this for the local stack.

### Jenkinsfile

```groovy
@Library('gitskiff') _

pipeline {
  agent any
  stages {
    stage('Start') { steps { script { gitskiff.start() } } }
    stage('Checks') {
      parallel {
        stage('Lint') { steps { script { gitskiff.check('lint') { sh 'bin/rubocop' } } } }
        stage('Test') { steps { script { gitskiff.check('test') { sh 'bin/rails test' } } } }
      }
    }
  }
  post { always { script { gitskiff.finish() } } }
}
```

| Step | Behavior |
| --- | --- |
| `start()` | Reads `GITSKIFF_PAYLOAD`, refuses triggers older than 5 minutes, reports the pipeline `in_progress` with `JOB_NAME#BUILD_NUMBER` and `BUILD_URL`. Called implicitly by the other steps; returns whether the build reports |
| `active()` | Whether this build reports to Gitskiff (false when started by hand, without a trigger) |
| `requested(key)` | Whether the trigger asked for the check (always true without a trigger) |
| `check(key, [buildResult: 'FAILURE']) { ... }` | Skips unrequested checks; otherwise reports `in_progress`, runs the body with `GITSKIFF_PAYLOAD` emptied, reports `success`, or `failure` with the error message as summary (marking stage and build failed and continuing, like `catchError`), or `cancelled` on abort |
| `finish()` | Maps `currentBuild.currentResult` (SUCCESS → success, UNSTABLE → warning, FAILURE → failure, ABORTED → cancelled, NOT_BUILT → skipped) and reports the pipeline `completed`; checks never reported become `cancelled` in Gitskiff |
| `report(body)` | One callback with the given JSON body (`status` / `conclusion` / …), the primitive the other steps use |
| `headSha()`, `checkout(credentialsId)` | The trigger's commit, and a checkout of it from the payload's clone URL |

Callbacks never fail the build: a lost one is covered by Gitskiff's timeouts, and a `404` (run already finished)
stops further reporting. A build Jenkins never finishes (agent lost, killed) is ended by Gitskiff's timeout sweep.

### Trust boundary

The pipeline reads the pull request's Jenkinsfile, so changes to it, to this library and to the scripts the
Jenkinsfile runs need a code owner's approval (`CODEOWNERS`); the checks' own content (tests, lint rules) is
reviewed like any code. Give the pipeline least-privilege credentials only (a read-only checkout token): the
Jenkinsfile of a pull request runs before it is approved. A repository without CODEOWNERS should make Jenkins
read the Jenkinsfile of the target branch instead.

## Customer deployments

`docker/compose.sh prod` has no Jenkins option. Customers run their own
Jenkins with their own plugins, nodes and credentials. As a reference, use
the root `Jenkinsfile` (stages and check commands), `docker/Dockerfile.ci`
(the toolchain image) and `docker/jenkins/plugins.txt`
(`docker-workflow`, `git`, `credentials-binding`, `generic-webhook-trigger`),
and the [Gitskiff Shared Library](#shared-library)
with its Jenkins setup (trigger, whitelist, global library).

## Gitskiff checks

The CI/CD loop of [cicd_design.md](../../docs/design/cicd_design.md) on this stack:

```
PR opened / new commit ──▶ Gitskiff job "ci" ──POST /generic-webhook-trigger/invoke?token=gitskiff-ci──▶ Jenkins
   (signed: X-Gitskiff-Signature, checked by the GWT whitelist before a build queues)
Jenkinsfile stages ──gitskiff.check(...)──▶ POST <callback_url> (Authorization: Bearer <callback token>) ──▶ PR checks tab, merge gate
```

| Piece | Where |
| --- | --- |
| Trigger | `genericTrigger` of the `gitskiff` job in `docker/jenkins/casc.yaml`: token `gitskiff-ci`, `GITSKIFF_PAYLOAD` = `$`, `GIT_REF` / `COMMIT_SHA` = `$.head_sha` (the PR head's Jenkinsfile and commit), only `event` `check_run.requested` builds, payload and variables never printed |
| Signature | `unclassified.whitelist` in `casc.yaml`: HMAC on every request, header `X-Gitskiff-Signature`, `HmacSHA256`, credential `gitskiff-signing-secret`; the `sha256=` prefix is accepted. Any source address (Gitskiff's differs between modes) |
| Library | `unclassified.globalLibraries` in `casc.yaml`: `gitskiff` from the seeded repository, `main`, path `integrations/jenkins/shared-library/`, version not overridable; see [Shared Library](#shared-library) |
| Callbacks | From the controller (`HttpURLConnection` in the library) to `http://gitskiff.test/api/v1/hooks/cicd/runs/<id>`; the controller resolves `gitskiff.test` like the checkout does ([How Jenkins reaches `gitskiff.test`](#how-jenkins-reaches-gitskifftest)) |
| Trust | Root `CODEOWNERS`: `/Jenkinsfile`, `/integrations/jenkins/`, `/CODEOWNERS` and the scripts the checks run need `@hm`'s approval; the seeded policy requires code owner review on the default branch |

### End-to-end checklist

Run on the stack after `bin/rails db:migrate`, `bin/dev --ci` (or a manual
`ci:seed` and recreating `jenkins`), with the Gitskiff repository pushed to
`demo-team/gitskiff`:

1. Open a pull request: the checks tab lists `ci/lint`, `ci/i18n`, `ci/api-docs`, `ci/go-test`, `ci/test`; the `gitskiff` job starts (cause "Gitskiff check_run.requested"), the checks move to running and then to their results without reloading the page; the merge box blocks until `ci/lint`, `ci/i18n` and `ci/test` passed.
2. **Rerun** one check on the PR: the next build runs only that stage; the others stay skipped and keep their earlier results.
3. Abort a running build in Jenkins: unreported checks end as cancelled; kill the agent container during a build: Gitskiff ends the run as timed out (run timeout of the job, default 60 minutes).
4. `curl -X POST 'http://localhost:8080/generic-webhook-trigger/invoke?token=gitskiff-ci' -H 'Content-Type: application/json' -H 'X-Gitskiff-Signature: sha256=00' -d '{}'`: refused, no build queued. **Send test** on the integration page: the ping is accepted and builds nothing.
5. A PR that changes `Jenkinsfile`: cannot be merged before `hm` approves (code owner review); a check command cannot read `GITSKIFF_PAYLOAD` (`sh 'test -z "$GITSKIFF_PAYLOAD"'` passes inside `gitskiff.check`).

## Scope and verification limits

- Application image publishing, deployment services and CD artifact storage
  are outside the v8 check loop.
- Commit and branch list status icons, and a notification when a required
  check fails (optional parts of CI/CD slice S6).
- The checklist above has not been run by the implementation; the stack
  configuration is validated statically.
