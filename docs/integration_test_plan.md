# Integration Test Plan — One Convention for Cases and Data

This is the single plan for the integration test layer of GitSkiff: how
the test database is built, what base data exists, and how every test case
prepares its own data. The three suites — API v2 (`bin/rails api:integration`), MCP
(`bin/rails mcp:integration`) and notification mail (`bin/rails mail:integration`) — plus any
future integration test follow the same rules.

Naming: everything is "integration" — the suites live in
`test/integration/{api/v2,mail,mcp}/`, the shared code in
`test/support/integration/` (module `IntegrationTests`), the rake entry
points are `api:integration` / `mcp:integration` / `mail:integration` with
the shared `integration:prepare` prerequisite.

**Status**: §2–§4 are **implemented** (`lib/tasks/integration.rake`,
`db/seeds/test.rb`, the suite rake tasks, the test-env storage in
`config/settings.yml`, `test/support/integration/`) and smoke-tested with
the converted `users_test.rb`. §5 (converting the remaining files) and §6
(cleanup) are pending — the old HTTP-based helpers still sit next to the
converted files and skip until their file is converted.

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
   depending on data another case left behind, no `skip if fixture missing`.
5. **In-process requests.** Cases are `ActionDispatch::IntegrationTest`s:
   full routing and middleware, no server, no ports, no HTTP client.

## 2. Database and environment preparation — `integration:prepare` (implemented)

`lib/tasks/integration.rake` defines the shared prerequisite; the three suite tasks
(`lib/tasks/api_integration.rake`, `mcp_integration.rake`, `mail_integration.rake`) live in
their old namespaces (`api:` / `mcp:` / `mail:`, task `integration`) and depend on it.

**Two entry points, same prerequisite:**

- `bin/integration-test` — the Procfile.dev-style way: `Procfile.test`
  starts every dependency as a real process (internal-API stub, integration
  gitaly with its own hooks tree, minio) and then runs the suite task with
  `INTEGRATION_GITALY_EXTERNAL=1`, so `integration:prepare` waits for the
  gitaly instead of starting its own. `INTEGRATION_TASK` picks the suite
  (default `api:integration`), `TEST=` picks a single file.
- `bin/rails api:integration` (or `mail:` / `mcp:`) — the bare rake way:
  `integration:prepare` itself starts a background-thread stub and spawns
  the gitaly, and leaves it running for the next run.

**Shared secrets** (`bin/gen-secrets`): the local twin of
`docker/secrets/init.sh` — generates hex values once into `tmp/secrets/`
(stable across restarts) and prints `export` lines. Every Procfile.dev /
Procfile.test service line evals them, so `GITSKIFF_INTERNAL_TOKEN`,
`SECRET_KEY_BASE`, the `ACTIVE_RECORD_ENCRYPTION_*` keys and
`SSH_GATE_STATUS_TOKEN` are shared stack-wide without anyone configuring
them; values already in `.env` always win.

`integration:prepare`, in order:

1. **Fail-fast checks**: the gitaly binary exists
   (`golang/gitaly/_build/bin/gitaly` — else "run `golang/build-all.sh`
   first") and Redis (`ENV['REDIS_URL']`) answers `ping`.
2. **Secrets**: `bin/gen-secrets` fills any unset `ENV` keys (see above) so
   the rendered gitaly config, Procfile-started services and the spawned
   test runner all authenticate with the same token.
3. **Internal-API stub** — `lib/integration_tests/internal_api_stub.rb`.
   gitaly runs pre/post-receive hooks on **every** ref update — branch
   creation, tags, and `UserCommitFiles` commits alike — and both gitaly's
   own gitlab client (`/api/internal/allowed`, `/pre_receive`,
   `/post_receive`) and the git-hook custom hooks
   (`/api/internal/authorize/hook`, `/authorize/hkupdate`) call back into
   Rails. A dead `GITSKIFF_RAILS_URL` therefore fails every git write, and
   the real Rails app cannot serve those callbacks either (the handler
   would answer on another thread with its own DB connection and could not
   see the caller's uncommitted test-transaction rows). The stub answers
   all five endpoints with allow-all responses in the exact JSON shapes of
   `Api::Internal::GitalyController` / `AuthorizeController`
   (`result: 0`, and `file_limitsize: 100` mirroring
   `RepoSizeStats#single_file_limit` — 0 would reject every push) and runs
   as a process (Procfile.test) or a rake thread (bare rake).
4. **Dedicated integration gitaly** — the safety-critical piece. Tests and
   development must never share a gitaly: `create_git_repo_with_retry!`
   removes a stale git directory at a reused disk path, disk paths are
   hashes of the repo id, and test-db ids *would* collide with dev-db ids —
   i.e. a shared gitaly would let tests **delete development repositories**.
   It runs on `127.0.0.1:9998` (`GITALY_INTEGRATION_PORT`) with storage
   `tmp/integration_repositories`, rendered from
   `golang/gitaly/gitaly.toml.tmpl` with `GITALY_STORAGE_NAME=127.0.0.1`
   (storage name unchanged, so `new_namespace_list` keeps working),
   `GITSKIFF_RAILS_URL` at the stub and `GITSKIFF_HOOK_DIR` at a dedicated
   hooks tree (`bin/render-integration-hooks` → `tmp/integration_hooks`):
   a copy of `golang/git-hook/_build` whose pre-receive / update configs
   point at the stub, with post-receive replaced by a no-op so test pushes
   never enqueue events into the shared dev Sidekiq. A rake-spawned
   instance is reused only while its recorded stub URL and token still
   match (`tmp/pids/gitaly-integration.pid`, logs in
   `tmp/integration_gitaly_logs/`); a stale one is replaced. The Rails
   side reaches it through the test-only `repositories.storages` entry in
   `config/settings.yml` (`tcp://127.0.0.1:9998`) — `GitalyClient.address`
   has a test-env branch exactly for this. The storage directory is wiped
   on every prepare (the DB is rebuilt too; gitaly resolves paths per RPC,
   no restart needed).
5. **Database rebuild**: `RAILS_ENV=test bin/rails db:drop db:create
   db:migrate db:seed`. `db:migrate` builds the schema, `db:seed` loads
   `db/seeds/001–004` (admin user, ticket presets, team roles, system
   settings — all idempotent, no demo seed) plus `db/seeds/test.rb`. Only
   the test database (`DB_NAME_TEST`) is ever touched.
6. **Test base seed** (`db/seeds/test.rb`): the 4 users + demo team of §3.
   Test-env only; production `db:seed` never loads it.
7. **Redis cleanup**: `del setting:new_namespace_list` so
   `Setting.new_namespace_list` falls back to the config default.
8. **Suite flag**: `INTEGRATION_SUITE=1`, which `IntegrationTests::TestCase`
   requires (cases skip under a plain `bin/rails test`, which also sweeps
   `test/integration/`).

## 3. Base fixture set — `db/seeds/test.rb` (implemented)

| Fixture | Identity | Role in demo team | Notes |
|---|---|---|---|
| `e2e-owner` | `e2e-owner@gitskiff.com` | owner | team creator; full control |
| `e2e-manager` | `e2e-manager@gitskiff.com` | manager | admin-level, cannot destroy the team |
| `e2e-dev` | `e2e-dev@gitskiff.com` | developer | code + tickets, no admin |
| `e2e-member` | `e2e-member@gitskiff.com` | member | read/write member, least privilege |

- Team: path `e2e-team`, owned by `e2e-owner`, members = the other three,
  created with the same recipe as `TicketCrudFixtures#fixture_team`
  (test/support/ticket_crud_fixtures.rb:20 — `Teams::BaseService` namespace
  creation + owner membership; builtin team roles come from seed 003).
- All four share password `Passw0rd!` and are pre-confirmed (Devise sign-in
  works without a mail round-trip).
- The super-admin from seed 001 (`administrator`) also exists but is only
  used by admin-scope cases.

**How cases use them** (principle 3): the demo team is *the* team context.
To test "manager can…, member cannot…", promote/demote the seeded user via
the existing team-role services inside the case, run the request, assert —
the transactional rollback restores the role for the next case. Personal
(person) namespace scenarios use `e2e-dev`'s personal namespace.

## 4. Shared infrastructure — `test/support/integration/`

Loaded automatically by the `test/support/**/*.rb` glob in
`test/test_helper.rb`.

### `test_case.rb` — `IntegrationTests::TestCase < ActionDispatch::IntegrationTest`

- `include ApiTestHelpers` (existing `api_token`, `assert_api_error`,
  `assert_paginated`) and `Devise::Test::IntegrationHelpers`.
- `self.use_transactional_tests = true` — rollback keeps cases independent;
  the run-level reset is `integration:prepare`'s job.
- **Entry-point guard**: every case skips unless `INTEGRATION_SUITE=1`, which
  `integration:prepare` sets. `bin/rails test` sweeps `test/integration/`
  too; without the guard the suite cases would fail there on the unprepared
  database (and on the missing integration gitaly).
- `Sidekiq::Testing.inline!` — EventBus fanout and mail delivery run
  synchronously inside the request.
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
  | `Config.user / team / repo` (`user_path` etc.) | `user_path → 'e2e-owner'`, `team_path → 'e2e-team'`, `repo_full_path → IntegrationTests::Fixtures.fixture_repo` |
  | `Config.token` (one hand-made PAT) | default PAT for `e2e-owner` with **all** scopes (`user:read repo:read …` × write) — no more `skip_if_insufficient_scope` skips; the helper stays for the negative-scope cases |

  The write-gating (`API_E2E_ALLOW_WRITE`) and the `API_E2E=1` skip in
  `setup` are dropped: every case is deterministic on a fresh DB, writes
  included.

### `fixtures.rb` — `IntegrationTests::Fixtures` (just-in-time builders)

Access to the base set: `e2e_owner / e2e_manager / e2e_dev / e2e_member /
e2e_team`. On-demand builders (principle 4):

| Builder | Built via (verified signatures) | Notes |
|---|---|---|
| `create_repo(namespace: e2e_team, path:, files:)` | `Repos::CreateService.new(user, params, team:).create` (app/services/repos/create_service.rb) — DB rows + real git repo + initial commit through Gitaly | unique `path` per case (`e2e-<suffix>`); a reused disk path is auto-cleaned (see §2.2) |
| `commit(repo:, branch:, path:, content:, message:)` | `Repos::Files::CommitService.new(user, repo, [{ method: 'add', file_path:, content: }], { branch:, message: }).call` → `multi_action` → Gitaly `UserCommitFiles` (lib/git_object/repository.rb:988); creates the branch too when it doesn't exist | more commits, new branches |
| `branch(repo:, name:, from: 'HEAD')` | `repo.repository.create_branch(name, from)` (lib/git_object/repository.rb:720) | refs fixtures |
| `tag(repo:, name:, target:)` | `repo.repository.add_tag(name, user:, target:, message:)` (lib/git_object/repository.rb:605) | annotated tags |
| `pull_request(repo:)` | `branch:` off the default + one `commit:` + the PR create service (locate `PullRequests::*Create*` during implementation) | replaces the out-of-band `API_E2E_PR_SOURCE_BRANCH` push |
| `release(repo:, tag:)` | `Releases::CreateService` (app/services/releases/create_service.rb) | releases fixture |
| `wiki_page(repo:, title:, content:)` / KB documents | existing wiki / knowledge-base services (git-backed through Gitaly) | deterministic, no more skip-if-missing |
| `oauth_client(user:)` | `OauthApplication.create!(confidential: false, dynamically_registered: true, …)` (pattern: test/integration/mcp_signed_requests_test.rb:19) | MCP OAuth cases |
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

### `openapi.rb` — `IntegrationTests::OpenAPI`

Loads `docs/api_v2/openapi.yaml` once per run and validates responses with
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
| `users_test.rb` | `API_E2E_USER`, `API_E2E_OTHER_USER` | `e2e_owner` + a second seeded user as "other" |
| `namespaces_test.rb` | user/team/foreign team | `e2e_team` + a second team created just-in-time for foreign cases |
| `repos_test.rb` | `API_E2E_REPO` (commits+tags), `API_E2E_EMPTY_REPO` | `create_repo(files:…)` + `commit`/`tag`; empty repo = second repo, no extra files |
| `refs_test.rb` | branches/tags of the fixture repo | `branch`/`tag` builders |
| `pulls_test.rb` | a PR if the dev DB happened to have one | `pull_request` builder — PR cases always run |
| `repo_lifecycle_test.rb` | API-created sandboxes reused across runs | same API-driven creation on a fresh DB; `API_E2E_ALLOW_WRITE` gate removed |
| `repo_issues_test.rb`, `tickets_test.rb`, `sprints_test.rb` | team/repo fixtures | `e2e_team` + on-demand repos; ticket presets from seed 002 |
| `knowledge_bases_test.rb` | team + foreign team | git-backed KB via the KB services |
| `repo_wiki_test.rb` | wiki pages if present | `wiki_page` builder |
| `attachments_test.rb` | repo + attachment | object storage: MinIO from `bin/dev`; skip only when MinIO is unreachable (see §7) |
| `e2e_helper.rb` | — | **deleted** (replaced by `IntegrationTests::TestCase` etc.) |

### MCP — `test/integration/mcp/`

- `mcp_e2e_helper.rb` **deleted**. OAuth cases move to
  `oauth_flow_test.rb` as `IntegrationTests::TestCase`: 401 `WWW-Authenticate` discovery,
  RFC 7591 dynamic registration (`POST /oauth/register`), authorize + PKCE
  S256 + consent (Devise `sign_in` replaces the scraped `/login` form), token
  issuance bound to the MCP resource, refresh, PAT rejection.
  Reference implementations already exist
  (`test/integration/oauth_authorization_flow_test.rb`,
  `mcp_signed_requests_test.rb`).
- **JSON-RPC tool-call cases are dropped**: `/mcp` is served by the Go
  binary behind nginx, not Rails, and every tool call is an API v2 request
  already covered by the api suite.

### Mail — `test/integration/mail/`

- `mail_e2e_helper.rb` **deleted**; `notification_mails_test.rb` becomes an
  `IntegrationTests::TestCase` using `IntegrationTests::MailInbox`: trigger events through integration
  requests, assert on `ActionMailer::Base.deliveries`, teardown clears the
  inbox. Mailpit, its reachability skip and the timeout polling disappear.

## 6. Configuration removal and limit relaxation

- `.env.example`: the whole `API_E2E_*` / `MCP_E2E_*` / `MAIL_E2E_*` /
  `MAILPIT_URL` block is deleted; the three helper `Config` classes go with
  the helpers.
- Dynamic-client registration rate limit
  (`rate_limit to: 20, within: 1.hour, by: remote_ip`,
  app/controllers/oauth_registrations_controller.rb:26): in-process requests
  share one IP, so test env gets a raised/disabled ceiling; production
  unchanged.
- `CLAUDE.md` API section: after conversion the files are ordinary Rails
  tests, but they must be run through the rake entry points
  (`bin/rails api:integration` etc.) because the suites rebuild `gitskiff_test` —
  never as part of `bin/rails test`.

## 7. Risks and notes

| Risk | Approach |
|---|---|
| Gitaly not running | `integration:prepare` fails fast before touching the DB |
| integration storage vs dev repositories | dedicated `tmp/integration_repositories`, wiped per run; dev `tmp/repositories` never touched |
| Reused repo ids after rollback leave stale git dirs | `create_git_repo_with_retry!` removes a stale dir at the same hashed disk path first (verified, app/services/repos/create_service.rb:113) |
| Attachments need object storage | MinIO from `bin/dev`; skip attachments cases only when unreachable (mirrors the old Mailpit skip) |
| Registration rate limit trips in-process | raised for test env (§6) |
| Parallel execution | stays off — one process against one prepared DB |
| Runtime | keep fixtures minimal (one repo, 2–3 commits, a branch, a tag); Gitaly RPCs are the slow path |

## 8. Implementation order

1. **Done** — `lib/tasks/integration.rake` (`integration:prepare`) + `db/seeds/test.rb`;
   the three suite rake tasks rewired; test-env storage split
   (`config/settings.yml`); smoke-tested end to end.
2. **Done** — `test/support/integration/` (`test_case.rb`, `fixtures.rb`,
   `openapi.rb`); smoke-tested with the converted `users_test.rb`; everything
   renamed from "e2e" to "integration" (directories, `IntegrationTests`
   module, rake tasks, tmp paths, `GITALY_INTEGRATION_PORT`).
3. Convert the remaining api/v2 files (repos/refs/pulls next — they prove
   the Gitaly builders; then tickets/sprints/wiki/KB/lifecycle). Retire
   `TicketCrudFixtures` (see §4).
4. `mail_inbox.rb` + `notification_mails_test.rb`.
5. `mcp/oauth_flow_test.rb`; drop the tool-call cases.
6. Delete the old helpers, `.env.example` block; relax the rate limit.
7. Update `docs/testing.md`, `docs/api_design.md`, `docs/development.md`,
   `CLAUDE.md`; fold this plan's final state into `docs/testing.md`.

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

## 9. Verification

```shell
# with Redis running (bin/dev not required)
bin/integration-test                                         # Procfile.test stack, api suite
INTEGRATION_TASK=mail:integration bin/integration-test       # mail suite
INTEGRATION_TASK=mcp:integration bin/integration-test        # mcp suite
TEST=test/integration/api/v2/users_test.rb bin/integration-test   # one file

# bare rake (starts thread stub + gitaly itself)
bin/rails api:integration     # rebuilds gitskiff_test + seeds, runs api/v2 in-process
```

Expected: all suites run from a fresh clone with zero `.env` integration
configuration; no fixture-missing skips; `gitskiff_test` and
`tmp/integration_repositories` rebuilt every run. Current state: the api
suite runs green end to end (users_test converted; the not-yet-converted
files skip; the pre-existing `openapi_spec_test` route-doc failure is
unrelated and fails on an unmodified tree too).
