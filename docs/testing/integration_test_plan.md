# Integration Test Plan — One Convention for Cases and Data

This is the single plan for the integration test layer of GitSkiff: how
the test database is built, what base data exists, and how every test case
prepares its own data. The integration suites — API v2
(`test/integration/api/v2/`), MCP OAuth (the `test/integration/oauth_*_test.rb`
files, `test/integration/api/v2/mcp_tokens_test.rb` and
`test/integration/api/v1/internal/oauth_test.rb`) and notification mail
(`test/integration/mail/`) — plus any future integration test follow the
same rules, and all of them run through the standard `bin/rails test`
command on the `Procfile.test` stack (see §2).

Naming: everything is "integration" — the suites live under
`test/integration/` (the API in `api/v2/`, the mail cases in `mail/`, the
OAuth cases beside them), the shared code in
`test/support/integration/` (module `IntegrationTests`), the stack manifest
is `Procfile.test` (started by `bin/test`), the DB preparation
is the `integration:db` rake task.

**Status**: the plan is **fully implemented**. §2–§4 (`Procfile.test`,
`lib/tasks/integration.rake`, `db/seeds/test.rb`, the test-env storage in
`config/settings.yml`, `test/support/integration/` incl. `mail_inbox.rb`),
§5 (every legacy file converted — the api / mcp / mail e2e helpers and their
`*_E2E_*` configuration are deleted) and §6 (cleanup) are done. The whole
tree runs through `bin/test` with **zero skips**
(398 runs / 4504 assertions at conversion time).

## 1. Core principles

1. **Test mode, test database, rebuilt from scratch.** Tests run in
   `RAILS_ENV=test` against `gitskiff_test`. Before a run, the rake
   prerequisite drops the old database, creates a new empty one, builds the
   schema through migrations and loads the basic seed data. A run never sees
   stale rows from the previous run.
2. **Base seed: 4 users + 1 demo team.** The basic seed creates four users
   and one team (see §3). Every test case that needs a *team* context runs in
   this demo team; anything else a case needs is prepared on the spot.
3. **4 users are enough.** Cases change a user's team role or permissions to
   the scenario being tested (owner → manager → developer → member), then
   assert. Do not invent new users when a role change on an existing one
   expresses the scenario.
4. **Just-in-time data preparation — the one rule that matters.** A case
   creates exactly the data it exercises, at the moment it needs it. Testing
   a repo scenario? Create the repos, prepare their data (commits, branches,
   tags, PRs), run the assertions. No pre-provisioned fixture zoo, no
   `skip if fixture missing`. A fixture is built once per test class
   (`TestCase.shared_fixture`, created by the first case that reads it) and
   shared by all cases of the class. Repo data is never cleaned up: what a
   case writes (branches, commits, pages, issues) stays, later cases work on
   top of it, and the run can be traced in `gitskiff_test` afterwards; the
   only reset is the database rebuild of the next run. Write cases use
   unique names (`itest-<hex>`) and assert on what they wrote, never on
   totals another write could shift — a class whose read cases compare
   totals keeps its writes in a separate sandbox fixture. Lanes of other
   classes write into the demo team and as alice at the same time, so a
   class comparing totals over a whole team or a user's `/user` lists builds
   that scope of its own: `IntegrationTests::Fixtures.create_team` (through
   `Teams::BaseService.create_team`, owned by `administrator`, members by
   role) / `create_user` (Users, Namespaces and Tickets do). Names created
   by the suites use the `itest` prefix.
5. **In-process requests.** Cases are `ActionDispatch::IntegrationTest`s:
   full routing and middleware, no server, no ports, no HTTP client.
6. **Fixed execution order.** Since cases build on the data earlier ones
   left, the order is part of the suite: `test/integration_plan.rb` lists
   every test file once, grouped into stages and lanes, and classes run in
   that order (test/support/test_ordering.rb replaces Minitest's shuffle;
   a class whose file is not planned aborts the run, and
   `test/integration_plan_test.rb` checks the list against the disk). The
   cases of a class run in the order they are defined. A case that needs
   an earlier case of its class declares it with `depends_on :test_x`
   above its definition and skips when that case did not pass.

## 2. Database and environment preparation — `Procfile.test` + `integration:db` (implemented)

**One runner for everything**: the standard `bin/rails test …` command runs
all test cases, integration suites included. `bin/test` wires
the world around it:

- `Procfile.test` (started by `bin/test` via foreman, the
  Procfile.dev way) runs every dependency as a real process: the
  internal-API stub, integration gitaly with its own storage and hooks
  tree, HTTP and SSH gates, lfsd, and a throwaway `--rm` minio (ports
  9100/9101, never the `bin/dev` container). When the test process exits,
  foreman SIGTERMs the whole stack — nothing outlives the run.
- The `test` process runs `RAILS_ENV=test bin/rails integration:db` first
  (`lib/tasks/integration.rake`): wait for gitaly, then rebuild
  `gitskiff_test` from scratch — drop / create / **migrate** an empty
  database and load the demo fixtures (`db/seeds/001–004` +
  `db/seeds/test.rb`). It also recreates `gitskiff_lfs_test`, ensures the
  MinIO LFS bucket exists, then releases lfsd's start marker; lfsd creates
  its own tables on boot.
- Then `RAILS_ENV=test bin/rails test ${TEST_ARGS}` runs —
  `config/environments/test.rb` configures the Rails side of the stack
  (gitaly storage address through the test section of
  `config/settings.yml`, `redis_cratos`, ActionMailer `:test`).
- `bin/test test/integration/api/v2/users_test.rb …` passes
  paths and minitest args through as `TEST_ARGS`; no arguments = the whole
  tree. A bare `bin/rails test` also loads the integration files, but
  without the stack's gitaly every case skips with a pointer to
  `bin/test`.

**Shared secrets** (`bin/gen-secrets`): the local twin of
`docker/secrets/init.sh` — generates hex values once into `tmp/secrets/`
(stable across restarts) and prints `export` lines. Every Procfile.dev /
Procfile.test service line evals them, so `GITSKIFF_INTERNAL_TOKEN`,
`SECRET_KEY_BASE`, the `ACTIVE_RECORD_ENCRYPTION_*` keys and
`SSH_GATE_STATUS_TOKEN` are shared stack-wide without anyone configuring
them; values already in `.env` always win.

What the stack consists of (processes from `Procfile.test`, DB work from
`integration:db` inside the `test` process):

1. **Internal-API stub** (`internal-api-stub`, port 9999) —
   `bin/integration-internal-api-stub` running
   `test/support/integration/internal_api_stub.rb`. gitaly runs pre/post-receive
   hooks on **every** ref update — branch creation, tags, and
   `UserCommitFiles` commits alike — and both gitaly's own gitlab client
   (`/api/v1/internal/allowed`, `/pre_receive`, `/post_receive`) and the
   git-hook custom hooks (`/api/v1/internal/authorize/hook`,
   `/authorize/hkupdate`) call back into Rails. A dead
   `GITSKIFF_RAILS_URL` therefore fails every git write, and the real Rails
   app cannot serve those callbacks either (the handler would answer on
   another thread with its own DB connection and could not see the
   caller's uncommitted test-transaction rows). The stub answers all five
   endpoints with allow-all responses in the exact JSON shapes of
   `Api::V1::Internal::GitalyController` / `AuthorizeController`
   (`result: 0`, and `file_limitsize: 100` mirroring
   `RepoSizeStats#single_file_limit` — 0 would reject every push).
   Exception: the checks of **real pushes** (`/allowed` with a protocol
   other than `web`, `/authorize/hook` carrying an `app_session`) come from
   git clients through the http-gate (item 4) while the test thread only
   waits on a child `git` process, so the stub forwards them verbatim
   (signature headers included) to the in-process Rails app — branch
   protection and the other push rules are enforced like in production.
2. **Dedicated integration gitaly** (`gitaly`, port 9998) — the
   safety-critical piece. Tests and development must never share a gitaly:
   `create_git_repo_with_retry!` removes a stale git directory at a reused
   disk path, disk paths are hashes of the repo id, and test-db ids *would*
   collide with dev-db ids — i.e. a shared gitaly would let tests
   **delete development repositories**. Rendered from
   `golang/gitaly/gitaly.toml.tmpl` with `GITALY_STORAGE_NAME=127.0.0.1`
   (storage name unchanged, so `new_namespace_list` keeps working), storage
   `tmp/integration_repositories`, `GITSKIFF_RAILS_URL` at the stub and
   `GITSKIFF_HOOK_DIR` at a dedicated hooks tree
   (`bin/render-integration-hooks` → `tmp/integration_hooks`): a copy of
   `golang/git-hook/_build` whose pre-receive / update configs point at the
   stub. Gitaly sends complete push receipts through Rails `/post_receive`;
   the custom post-receive binary is a no-op. When RailsServer is running,
   the stub forwards both allowed and post_receive, including web writes.
   Git-client tests drain pending receipts after each push. Isolated service
   tests without RailsServer still use canned hook replies and do not cover
   the event lifecycle. Logs in
   `tmp/integration_gitaly_logs/`. The Rails side reaches it through the
   test-only `repositories.storages` entry in `config/settings.yml`
   (`tcp://127.0.0.1:9998`) — `Gitaly::Client.address` has a test-env branch
   exactly for this. The storage directory is wiped on every run (the DB is
   rebuilt too; gitaly resolves paths per RPC, no restart needed). The
   rendered config ends with a `[backup]` section — the one the image
   entrypoint adds from `GITALY_BACKUP_URL` — pointing at a file sink,
   `tmp/integration_backups` (wiped with the storage), so
   `integration/git/repo_backup_test.rb` runs the backup / restore cycle
   against this gitaly without MinIO; the cases skip when a gitaly without
   the section is what answers.
3. **Throwaway minio** (`minio`, loopback 9100/9101) — its own `--rm`
   container, never the `bin/dev` one; the test process overrides
   `MINIO_ENDPOINT` to it. The LFS bucket is ensured before lfsd starts;
   attachment buckets are created on demand. Dies with the stack.
4. **Integration http-gate** (`http-gate`, 127.0.0.1:9996) — rendered by
   `bin/render-integration-http-gate` from the dev template: authorizes
   against the Rails app the test process serves in-process on 9997
   (`IntegrationTests::RailsServer`, a Puma thread — cases are
   non-transactional, so it sees every row they wrote), dials the
   integration gitaly with the shared internal token. `bin/test`
   rebuilds the binary when its Go sources are newer. Logs in
   `tmp/integration_gate_logs/`.
5. **Integration ssh-gate** (`ssh-gate`, 127.0.0.1:9994) — rendered by
   `bin/render-integration-ssh-gate`, authorizes against the in-process
   Rails app and dials the integration gitaly. `bin/test`
   creates a temporary host key for the run. Logs in
   `tmp/integration_ssh_gate_logs/`.
6. **Integration nginx** (`nginx`, 127.0.0.1:9993 HTTP / 9992 SSH) — the
   client entry point, as the gateway is in production.
   `bin/render-integration-nginx` copies the production `docker/nginx`
   config unchanged (`nginx.conf`, `proxy_params`, `conf.d/`, `stream.d/`)
   with `docker/nginx/test/` as its env directory (upstreams at the
   Rails 9997, http-gate 9996 and ssh-gate 9994 ports; `/mcp` points at an
   unused port) and rewrites only the two listen lines, checking that both
   rewrites applied. `bin/integration-nginx` runs it in the production
   `nginx:alpine` image and picks the container network: `host` when the
   Docker daemon shares the test run's network namespace (Linux Docker
   Engine, the Jenkins check container on DinD), `bridge` with
   `host.docker.internal` when the daemon runs in a VM (macOS, Docker
   Desktop). `INTEGRATION_NGINX_NETWORK=host|bridge` overrides it. Logs in
   `tmp/integration_nginx_logs/nginx.log`.
7. **Integration lfsd** (`lfsd`, 127.0.0.1:9995) — waits for
   `integration:db` to recreate `gitskiff_lfs_test`, then auto-migrates its
   tables. It accepts only requests signed by the integration gates (and
   Rails); its `EXTERNAL_URL` is the nginx entry point, so batch hrefs send
   object uploads through nginx and http-gate as in production. It stores
   LFS objects in the throwaway MinIO bucket using presigned URLs.
8. **Test process** (`test`) — `RAILS_ENV=test bin/rails integration:db`
   then `RAILS_ENV=test bin/rails test ${TEST_ARGS}`. `integration:db`
   (lib/tasks/integration.rake): wait for the gitaly port, rebuild the
   database — `RAILS_ENV=test bin/rails db:drop db:create db:migrate
   db:seed`, where `db:migrate` builds the schema on an **empty database**
   and `db:seed` loads `db/seeds/001–004` (admin user, ticket presets,
   team roles, system settings — all idempotent, no demo content) plus
   `db/seeds/test.rb` (the demo base of §3 reused from db/seeds/demo/00–02
   + the test extras; test-env only, production `db:seed` never loads it) —
   and clear the runtime-settings
   key (`del setting:new_namespace_list` so `Setting.new_namespace_list`
   falls back to the config default). Only the test database
   (`DB_NAME_TEST`) is ever touched.

## 3. Base fixture set — `db/seeds/test.rb` (implemented)

The base set **reuses the demo seed's own base** (db/seeds/demo/00–02):
db/seeds/test.rb loads those three seed files in the test environment, so
the test database holds exactly the rows a fresh install gets from
`seeder:install` — one implementation in db/seeds, no parallel test copy.
(The demo seed mirrors nothing back; it is the source.)

| Fixture | Identity | Role in demo team | Notes |
|---|---|---|---|
| `administrator` | `demo-admin`, super admin from seed 001 | — (not a member) | instance-level actor only: admin panel, foreign teams it owns |
| `demo-alice` | `demo-alice@example.com` | owner | the primary actor: repos, branches, PRs, tickets — and the team owner |
| `demo-bob` | `demo-bob@example.com` | manager | team-management authority below the owner |
| `demo-eve` | `demo-eve@example.com` | maintainer | review authority: Repo Maintainer on every team repo (edits / closes any pull request, deletes comments), no settings or team management |
| `demo-carol` | `demo-carol@example.com` | developer | code read-write: repos, branches, PRs |
| `demo-dave` | `demo-dave@example.com` | member | tickets/documents read-write, repositories read-only |
| `demo-jenkins` | `demo-jenkins@example.com` | contractor | tickets / documents read-only, no repository access — the least-privilege actor |

- Team: path `demo-team` ("Demo Team"), owned by `demo-alice`, members =
  all six demo users — created by db/seeds/demo/01_users.rb + 02_team.rb
  (`Teams::BaseService` namespace creation + owner membership; builtin team
  roles from seed 003, default labels included).
- Test extras on top of the demo base — the parts db/seeds has no
  counterpart for, so they live in db/seeds/test.rb: the
  `need_change_password` flag is cleared for the demo users and the
  administrator (passwords stay `User::INITIAL_PASSWORD`; the first-login
  change would block automated actors), and every user gets one OAuth
  application (agent-style, RFC 7591 shape, `"<username> agent"`) for the
  OAuth / MCP cases — this replaced the never-implemented
  `OAUTH_BUILTIN_APP_UIDS` env mechanism.
- The demo **content** seeds are NOT loaded (03 sprint + tickets, 04–05
  knowledge base / avatars): cases prepare their data just-in-time (§1.4)
  and count what they created.
- The `alice` / `bob` / `eve` / `carol` / `dave` / `jenkins` fixture helpers (§4)
  return demo-alice / demo-bob / demo-eve / demo-carol / demo-dave / demo-jenkins;
  `user_path` resolves to `demo-alice`.

**How cases use them** (principle 3): the demo team is *the* team context.
To test "manager can…, member cannot…", promote/demote the seeded user via
the existing team-role services inside the case, run the request, assert —
TestCase's teardown restores the seeded roles (`restore_base_roles!`), since
cases are non-transactional. Personal (person) namespace scenarios use
`alice`'s personal namespace. The role ladder to keep in mind: own and
manage (alice, bob) → review the repositories (eve, the maintainer) → write
code (carol) → write tickets only (dave) → read only (jenkins); team
authority stays inside the team (alice / bob), while `administrator` is only
the instance super admin — admin-panel scenarios and the foreign teams it
owns. It reaches an existing demo-team repository as Repo Owner
(`User#repo_access_level` answers Owner everywhere), but creating one is a
team gate that needs an active membership (`TeamPolicy#create_repo!`): pass
`user: alice` to `create_repo` for demo-team repositories. A case that
needs one of these roles signs in as that seeded member (the maintainer is
`eve`) and builds a team of its own only for custom roles or totals over a
whole team.

## 4. Shared infrastructure — `test/support/integration/`

Loaded automatically by the `test/support/**/*.rb` glob in
`test/test_helper.rb`.

### `test_case.rb` — `IntegrationTests::TestCase < ActionDispatch::IntegrationTest`

- `include ApiTestHelpers` (existing `api_token`, `assert_api_error`,
  `assert_paginated`) and `Devise::Test::IntegrationHelpers`.
- `self.use_transactional_tests = false`, on purpose: after a run
  `gitskiff_test` keeps every row the cases wrote, so results can be traced
  and confirmed in the database. Isolation comes from the run-level reset —
  `integration:db` rebuilds the database when the next run starts — from
  teardown hooks that restore the seeded base state (roles), and from
  fixtures that never depend on another case's data (builders uniquify
  names where uniqueness is enforced).
- **Gitaly guard**: a case skips when the integration gitaly (port
  `GITALY_INTEGRATION_PORT`, default 9998) is unreachable — a bare
  `bin/rails test` without the `Procfile.test` stack then skips with a
  pointer to `bin/test` instead of failing on
  connection-refused.
- `Sidekiq::Testing.inline!` — EventBus fanout and mail delivery run
  synchronously inside the request. The one exception is
  `Git::PostReceiveJob`: a hook callback must return before its push is
  processed, so what the callbacks hand to it is recorded at `perform_later`
  (`capture_enqueues`, `test/support/release_test_helpers.rb`) instead of
  being queued or run, and the git client runs the receipts by hand
  (`perform_push_events!`, reading them back from the database). Jobs a
  request hands over through `set(...).perform_later` are taken the same
  way by `capture_configured_enqueues`; no case swaps the queue adapter or
  reads `enqueued_jobs`.
- **Request surface — deliberately shaped like the old `ApiE2E::Client` so
  converting the 12 files stays mechanical** (a wrapped
  `Response(status:, headers:, body:, json:)` with `.header(name)`, `json`
  parsed from the integration `response`):

  | Old (`ApiE2E::TestCase`) | New (`IntegrationTests::TestCase`) |
  |---|---|
  | `get('/x', scope: 1)` | `api_get('/x', scope: 1)` (query kwargs, default token) |
  | `post('/x', body)` | `api_post('/x', body)` (positional body kept) |
  | `patch/put/delete` | `api_patch/api_put/api_delete` |
  | `get(path, token: 'x')` | `api_get(path, token: 'x')` |
  | `Client.request(:post, p, form:)` | `api_post(p, form: [...])` (multipart) |
  | `assert_status 200, resp` / `assert_error resp, 401, 'code'` / `assert_paginated resp` / `assert_matches_spec resp, :get, '/x'` | unchanged names |
  | `Config.user / team / repo` (`user_path` etc.) | `user_path → 'demo-alice'`, `team_path → 'demo-team'` (DemoSeed constants), `repo_full_path → IntegrationTests::Fixtures.fixture_repo` |
  | `Config.token` (one hand-made PAT) | default PAT for `alice` with **all** scopes (`user:read repo:read …` × write) — no more `skip_if_insufficient_scope` skips; the helper stays for the negative-scope cases |

  The write-gating (`API_E2E_ALLOW_WRITE`) and the `API_E2E=1` skip in
  `setup` are dropped: every case is deterministic on a fresh DB, writes
  included.

### `fixtures.rb` — `IntegrationTests::Fixtures` (just-in-time builders)

Access to the base set: `alice / bob / eve / carol / dave / jenkins /
administrator / demo_team` / `foreign_team`. On-demand builders (principle 4):

| Builder | Built via (verified signatures) | Notes |
|---|---|---|
| `create_repo(namespace: demo_team, path:, files:)` | `Repos::CreateService.new(user, params, team:).create` (app/services/repos/create_service.rb) — DB rows + real git repo + initial commit through Gitaly | unique `path` per fixture (`itest-<name>`, suffixed when taken); a reused disk path is auto-cleaned (see §2.2) |
| `commit(repo:, branch:, path:, content:, message:)` | `Repos::Files::CommitService.new(user, repo, [{ method: 'add', file_path:, content: }], { branch:, message: }).call` → `multi_action` → Gitaly `UserCommitFiles` (lib/git_object/repository.rb:988); creates the branch too when it doesn't exist | more commits, new branches |
| `branch(repo:, name:, from: 'HEAD')` | `repo.repository.create_branch(name, from)` (lib/git_object/repository.rb:720) | refs fixtures |
| `tag(repo:, name:, target:)` | `repo.repository.add_tag(name, user, target, message)` — positional (app/models/repository.rb) | annotated tags |
| `pull_request(repo:)` | `branch:` off the default + one `commit:` + the PR create service (locate `PullRequests::*Create*` during implementation) | replaces the out-of-band `API_E2E_PR_SOURCE_BRANCH` push |
| `release(repo:, tag:)` | `Releases::CreateService` (app/services/releases/create_service.rb) | releases fixture |
| `kb_doc(team:, name:)`, `kb_folder(team:, name:)` | `KnowledgeBases::SpaceService` / `KnowledgeBases::EntryService` (PostgreSQL-backed) | deterministic, no more skip-if-missing |
| `oauth_client(user:)` | `OauthApplication.create!(confidential: false, dynamically_registered: true, …)` (pattern: test/integration/api/v2/mcp_tokens_test.rb:19) | MCP OAuth cases |
| `role!(user:, :manager)` | team-role services | promote/demote per scenario, rollback restores |

Known cleanup during conversion: `TicketCrudFixtures#fixture_team`
(test/support/ticket_crud_fixtures.rb) calls `Team.builtin_roles`, which
**does not exist** — that helper (and the integration tests including it) is
broken today and explains part of the failing `rails test` suite. Its users
migrate to `IntegrationTests::Fixtures`; the module is deleted once nothing includes it.

Every gitaly ref update runs the receive hooks — including the ones coming
from in-process `UserCommitFiles` writes — which is exactly why §2 wires the
stub and the hooks tree; without them no fixture builder could create a
branch, tag or commit.

### `git_client.rb` / `rails_server.rb` — real git clients (`IntegrationTests::GitClient`)

Included into `TestCase`. `git_clone(repo, user:)` clones through the
integration nginx (and from there http-gate) with a freshly minted PAT
embedded in the URL
(`http://<username>:<pat>@127.0.0.1:9993/<ns>/<repo>.git`); `token:` /
`username:` override it for the negative cases, `user: nil` is anonymous.
`git_commit(work, message:, files:, branch:)`, `git_tag`, `git_pull` and
`git_push(work, *refspecs, expect: :success | :failure)` drive the working
copy (temp dir, removed at teardown); an accepted push runs the
`Git::PostReceiveJob`s its post-receive enqueued before returning, so push
events, PR refreshes and branch / tag cleanup are done. One push can carry
any number of commits, branches and tags, which also makes it the fastest
way to prepare git data. `ssh_clone` uses a test-generated SSH key through
nginx's stream listener to ssh-gate; `git_lfs_track` and `git_lfs_pull`
drive real git-lfs transfers through nginx and http-gate (and ssh-gate),
which sign them on to lfsd. No case sets `lfs.url`: git-lfs derives
`<remote>.git/info/lfs` from the remote, as it does for users. Before the
first git command, `ensure_stack!` checks that a request through nginx is
answered by the gate (not nginx's own 502). Only cases that test a
bypass on purpose (lfsd rejecting unsigned requests) use the component
ports directly. All real git clients stay in the `git` lane.
Cases: `test/integration/git/`, plus `test/integration/nginx/`: routing of
each gateway location to its backend, and transfers above the 100m body
cap (`large_transfer_test.rb`, a few hundred MB; set
`INTEGRATION_LARGE_TRANSFERS=0` to skip it).

### `openapi.rb` — `IntegrationTests::OpenAPI`

Loads `docs/api/v2/openapi.yaml` once per run and validates responses with
`JSONSchemer.openapi` (`assert_matches_spec`), replacing the HTTP fetch of
`/openapi.json`. The `bin/rails api:docs:check` coupling is untouched.

### `mail_inbox.rb` — `IntegrationTests::MailInbox`

Replaces the Mailpit HTTP client: with inline Sidekiq and
`delivery_method :test`, a request that publishes an event delivers
synchronously into `ActionMailer::Base.deliveries`. Helpers:
`assert_mail_delivered(to:, subject_includes:)`, `last_mail_to(addr)`,
`clear_deliveries` (teardown). No polling, no `MAIL_E2E_TIMEOUT`.

## 5. Converting the existing suites

### API v2 — `test/integration/api/v2/` (12 files)

Cases keep their names and assertions; the request layer switches to
`api_get`/`api_post` and every `ApiE2E::Config` fixture becomes a builder
call:

| File | Old dependency | After |
|---|---|---|
| `users_test.rb` | `API_E2E_USER`, `API_E2E_OTHER_USER` | `alice` + a second seeded user as "other" |
| `namespaces_test.rb` | user/team/foreign team | `demo_team` + a second team created just-in-time for foreign cases |
| `repos_test.rb` | `API_E2E_REPO` (commits+tags), `API_E2E_EMPTY_REPO` | `create_repo(files:…)` + `commit`/`tag`; empty repo = second repo, no extra files |
| `refs_test.rb` | branches/tags of the fixture repo | `branch`/`tag` builders |
| `pulls_test.rb` | a PR if the dev DB happened to have one | `pull_request` builder — PR cases always run (absorbs the old `test/integration/api/v2/pull_requests_test.rb`, which was deleted: its skip-if-no-PR probe started running on the retained post-run data and failed on stale assumptions) |
| `repo_lifecycle_test.rb` | API-created sandboxes reused across runs | same API-driven creation on a fresh DB; `API_E2E_ALLOW_WRITE` gate removed |
| `repo_issues_test.rb`, `tickets_test.rb`, `sprints_test.rb` | team/repo fixtures | `demo_team` + on-demand repos; ticket presets from seed 002 |
| `knowledge_bases_test.rb` | team + foreign team | git-backed KB via the KB services |
| `attachments_test.rb` | repo + attachment | object storage: MinIO from `bin/dev`; skip only when MinIO is unreachable (see §7) |
| `e2e_helper.rb` | — | **deleted** (replaced by `IntegrationTests::TestCase` etc.) |

### MCP — formerly `test/integration/mcp/`

- `mcp_e2e_helper.rb` **deleted**; the directory is gone. Its OAuth cases are
  in-process cases now, each on the real Rails app: 401 `WWW-Authenticate`
  discovery, RFC 7591 dynamic registration (`POST /oauth/register`) and tokens
  bound to the requested resource in `test/integration/oauth_discovery_test.rb`;
  authorize + PKCE S256 + consent (Devise `sign_in` replaces the scraped
  `/login` form), the code exchange, refresh rotation and revocation in
  `test/integration/oauth_authorization_flow_test.rb`; the OAuth applications
  settings page in `test/integration/oauth_applications_management_test.rb`;
  MCP-audience tokens refused by API v2 in
  `test/integration/api/v2/mcp_tokens_test.rb`; the internal introspect and
  exchange endpoints in `test/integration/api/v1/internal/oauth_test.rb`.
- **JSON-RPC tool-call cases are dropped**: `/mcp` is served by the Go
  binary behind nginx, not Rails, and every tool call is an API v2 request
  already covered by the api suite; the Go unit tests (`make -C golang/mcp
  test`) cover the server end to end against a fake Rails.

### Mail — `test/integration/mail/`

- `mail_e2e_helper.rb` **deleted**; `notification_mails_test.rb` becomes an
  `IntegrationTests::TestCase` using `IntegrationTests::MailInbox`: trigger events through integration
  requests, assert on `ActionMailer::Base.deliveries`, teardown clears the
  inbox. Mailpit, its reachability skip and the timeout polling disappear.

## 6. Configuration removal and limit relaxation

- **Done**: the whole `API_E2E_*` / `MCP_E2E_*` / `MAIL_E2E_*` /
  `MAILPIT_URL` block is deleted from `.env.example` — the legacy files are
  inert placeholders now (they always skip) until rewritten on the
  in-process recipe; the three helper `Config` classes go with the helpers.
- **Done**: Dynamic-client registration rate limit
  (`rate_limit to: 20, within: 1.hour, by: remote_ip`,
  app/controllers/oauth_registrations_controller.rb): in-process requests
  share one IP and the Redis counter persists across runs, so the test
  environment gets a ceiling of 100 000; production keeps 20/hour/IP.
- `docs/api/api_design.md`: after conversion the files are ordinary Rails
  tests, run with the standard `bin/rails test` through
  `bin/test` (the wrapper rebuilds `gitskiff_test` and starts
  the `Procfile.test` dependency stack).

## 7. Risks and notes

| Risk | Approach |
|---|---|
| Gitaly not running | `integration:db` waits for the port, then aborts with a pointer to `bin/test`; a bare `bin/rails test` skips integration cases |
| integration storage vs dev repositories | dedicated `tmp/integration_repositories`, reset before test Gitaly starts each run; dev `tmp/repositories` never touched |
| Reused repo ids after rollback leave stale git dirs | `create_git_repo_with_retry!` removes a stale dir at the same hashed disk path first (verified, app/services/repos/create_service.rb:113) |
| Attachments need object storage | throwaway minio from `Procfile.test` (ports 9100/9101, `--rm`); `MINIO_ENDPOINT` override on the test process |
| Registration rate limit trips in-process | raised for test env (§6) |
| Parallel execution | `bin/integration-run` (started by `bin/test`) runs the stages of `test/integration_plan.rb` in order and the lanes of a stage as parallel `bin/rails test` processes on the one `gitskiff_test` (`INTEGRATION_LANES` caps them; `--serial`, `--stage`, `--lane`, `--failed`, `--fail-fast`; logs in `tmp/integration_logs/`; every `INTEGRATION_PROGRESS` seconds, default 10, a progress line per stage fed by `test/support/progress_reporter.rb`). Lane rules: only the `git` lane runs git clients (the in-process RailsServer and the post-receive queue exist once — `GitClient.ensure_stack!` enforces it); global-settings writers live in the `settings` stage; suites built on stub classes instead of the application form the `standalone` stage, run by plain `ruby` without Rails (a Rails test process skips them, and a selection naming them runs them the same way); classes comparing totals over a team or a user's lists build their own (`Fixtures.create_team` / `create_user`) and may run in any lane |
| Runtime | keep fixtures minimal (one repo, 2–3 commits, a branch, a tag); Gitaly RPCs are the slow path |

## 8. Implementation order

1. **Done** — `Procfile.test` + `bin/test` + `lib/tasks/integration.rake`
   (`integration:db`) + `db/seeds/test.rb`; test-env storage split
   (`config/settings.yml`); smoke-tested end to end.
2. **Done** — `test/support/integration/` (`test_case.rb`, `fixtures.rb`,
   `openapi.rb`); smoke-tested with the converted `users_test.rb`; everything
   renamed from "e2e" to "integration" (directories, `IntegrationTests`
   module, rake tasks, tmp paths, `GITALY_INTEGRATION_PORT`).
3. Convert the remaining api/v2 files (repos/refs/pulls next — they prove
   the Gitaly builders; then tickets/sprints/KB/lifecycle). Retire
   `TicketCrudFixtures` (see §4).
4. `mail_inbox.rb` + `notification_mails_test.rb`.
5. The MCP OAuth cases as the root-level `test/integration/oauth_*_test.rb`
   files (§5; there never was an `mcp/oauth_flow_test.rb`); drop the
   tool-call cases.
6. Delete the old helpers, `.env.example` block; relax the rate limit.
7. Update `docs/testing/testing.md`, `docs/api/api_design.md`, `docs/operations/development.md`,
   `CLAUDE.md`; fold this plan's final state into `docs/testing/testing.md`.

Each step leaves the repo green; old suites keep working until their
replacement lands.

**Collateral fixes landed with step 2** (the fixtures were the first caller
of code no web flow exercises):

- `Repos::Files::CommitService` — dead code with three real bugs: bare
  `options` (the base class exposes `params`), a `super` call in `validate!`
  with no superclass method (the service never included `Validatable`), and
  a `repo.overflow_message` validator for a method that exists nowhere.
  All three fixed; the service now produces real commits.
- `config/environments/test.rb` — `config.redis_cratos` (git gc lock
  handle, set in development/production only) was missing, so
  `Repo#git_gc_locked?` raised `NoMethodError` everywhere in test env. The
  file used to be gitignored with its `.example` still holding the pre-fork
  GitLab template; it is now committed directly (the test environment is
  shared infrastructure, not per-machine config) and the `.example` is
  gone.
- `Repos::CreateService`-created fixtures pass `name:` (required) — the
  fixtures builder now defaults it to `path`.

**Collateral fixes landed with the §5 conversion** (the first callers these
endpoints ever had — the legacy suites skipped before they could run):

- `AttachmentSerializer` did not exist — every success response of the
  attachments API (list / show / create / rename) raised
  `NameError` → 500. Created per the documented `FileAttachment` schema.
- `AttachFile.upload_tmp_file` never ensured its MinIO bucket (unlike every
  other upload path), so the first attachment upload on a fresh MinIO
  failed as `NoSuchBucket` swallowed into a nil result. Now calls
  `ensure_bucket` first, like `Releases::ArchiveJob`.
- `config/environments/test.rb` set `perform_deliveries = false` alongside
  `delivery_method = :test`, making every `deliver_now` a silent no-op and
  `ActionMailer::Base.deliveries` always empty (contradicting its own
  comment). Deliveries are performed now.
- `TestCase#token_for` mints a PAT per case and the teardown deletes them
  again — without the cleanup, one run mints hundreds of tokens for the
  same users and trips the 50-active-tokens validation mid-run.
- KB fixtures (`Fixtures.kb_folder`) ensure the team knowledge base repo
  exists first: folders created before the first document write are stamped
  `repo_id 0` and stay invisible to the API scope — order-dependent
  failures otherwise.
- `bin/test` no longer forwards the test paths to
  `foreman start` (foreman reads them as process names and errors); they
  travel through `TEST_ARGS` only.

## 9. Verification

```shell
# with Redis running (bin/dev not required)
bin/test                                            # rebuild DB + run ALL tests
bin/test test/integration/api/v2/users_test.rb      # one file
bin/test test/integration/api/v2                    # one directory
```

Expected: runs from a fresh clone with zero `.env` integration
configuration; no fixture-missing skips; `gitskiff_test` and
`tmp/integration_repositories` rebuilt every run; every stack process
(including the `--rm` minio container) dead after the run. Current state:
the converted `users_test.rb` runs green; the not-yet-converted files
skip; the full tree runs green (the legacy breakage that failed on an
unmodified tree — OauthDiscovery rate limit, TeamSprintsCrud, Admin
panels/settings, SystemSetting masking, ReleaseArchiveMinio, the
openapi_spec catch-all — was fixed along the way, including one real app
bug: Releases::ArchiveJob never ensured its MinIO bucket).
