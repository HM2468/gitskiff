# Testing

## How tests run — the contract

1. **One runner for everything**: the standard `bin/rails test …` command
   executes all test cases, integration suites included.
2. **Test database**: runs use `gitskiff_test`, rebuilt from scratch for
   every full run — drop / create / **migrate** an empty database, then load
   the demo fixtures (`db/seeds/001–004` + `db/seeds/test.rb`: the admin
   user, ticket presets, four users + `e2e-team`).
3. **Dependencies come from `Procfile.test`**: internal-API stub (9999),
   integration gitaly (9998, own storage `tmp/integration_repositories` +
   own hooks tree), throwaway minio (9100). Nothing is started by hand and
   the Rails process never spawns daemons itself.
4. **Tests prepare their own data** just-in-time
   (`IntegrationTests::Fixtures`): every case builds exactly the users /
   repos / commits it asserts on. No pre-provisioned fixture zoo, no
   skip-if-missing — the run result is all you need to look at.
5. **The stack runs under `RAILS_ENV=test`**, so
   [config/environments/test.rb](../config/environments/test.rb) configures
   the Rails side of `Procfile.test` (gitaly storage address via the test
   section of `config/settings.yml`, `redis_cratos`, ActionMailer `:test`
   deliveries).
6. **When the test process exits, foreman kills every stack process** —
   including the `--rm` minio container. Nothing outlives the run.

```bash
bin/integration-test                                          # everything: rebuild DB + all tests
bin/integration-test test/integration/api/v2/users_test.rb    # one file
bin/integration-test test/models test/services                # a selection
bin/integration-test --name=/events/                           # minitest args pass through
```

`bin/integration-test` starts `Procfile.test` with foreman and passes the
arguments to `bin/rails test` as `TEST_ARGS`. A bare `bin/rails test …`
also runs integration files — they need the stack's gitaly, so without it
they skip with a pointer to `bin/integration-test` (a bare run also skips
the DB rebuild, so it keeps whatever `gitskiff_test` last held; migrate it
first when there are pending migrations).

| Suite | Location | Status |
|-------|----------|--------|
| Unit / mailer | `test/models`, `test/services`, `test/jobs`, `test/mailers`, … | runs |
| API v2 integration | `test/integration/api/v2/` | `users_test.rb` converted (in-process); the other files are legacy HTTP clients that skip unless their `*_E2E_*` env vars are set ([plan](integration_test_plan.md)) |
| Notification mail integration | `test/integration/mail/` | legacy, being converted ([plan](integration_test_plan.md)) |
| MCP server integration | `test/integration/mcp/` | legacy, being converted ([plan](integration_test_plan.md)) |
| API v2 spec check | `docs/api_v2/` | `bin/rails api:docs:check` (needs nothing) |

Known pre-existing failures (fail on an unmodified tree too): the legacy
tests above that still depend on development-database fixtures or hit the
in-process rate limit, and `openapi_spec_test`'s `/*unmatched` route. They
are being fixed file by file as the conversion progresses.

Notification mail previews (every event template, rendered through the real presenters) are at http://gitskiff.com/rails/mailers in development.

## API v2 integration tests

`test/integration/api/v2/*_test.rb` exercise the API in-process against the rebuilt test database and validate every response against the bundled OpenAPI document. Files are being converted one by one ([plan](integration_test_plan.md)); `users_test.rb` is done, the rest still follow the legacy HTTP recipe below and need the `.env` setup.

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
   API_E2E_PR_SOURCE_BRANCH=     # optional: sandbox branch the PR write tests open PRs from, default e2e-pr-source
   ```
3. Run:
   ```bash
   bin/integration-test test/integration/api/v2    # this directory (whole tree: bare bin/integration-test)
   bin/integration-test --name=/events/            # tests matching a pattern
   API_E2E_ALLOW_WRITE=1 bin/integration-test      # legacy files: also run the write tests
   ```

Legacy files are GET-only. Write calls are skipped unless `API_E2E_ALLOW_WRITE=1` (the token then also needs the write scopes). Issue / wiki write tests run in the sandbox repo, which is created through `POST /namespaces/{namespace_path}/repos` on first use and reused afterwards — the API can't delete repos, so remove it in the Web UI if needed. Pull request write tests open PRs in the sandbox repo from `API_E2E_PR_SOURCE_BRANCH` into its default branch and close them again (the API can't delete PRs or create commits, so push that branch once, with at least one commit the default branch doesn't have; the tests skip until it exists).

## MCP server integration tests

`test/integration/mcp/*_test.rb` act as an AI agent against the **running** stack (nginx → `gitskiff-mcp` → Rails): discovery from the 401 challenge, dynamic client registration, sign-in, consent and the code + PKCE exchange for MCP tokens, then MCP sessions, the tool catalog and tool calls. They also check that MCP tokens are rejected by `/api/v2` directly and that tools outside the token's scopes fail. This suite is still on the legacy HTTP recipe (conversion pending, see the [plan](integration_test_plan.md)). Go unit tests live in `golang/mcp` (`make -C golang/mcp test`).

1. Build and start the MCP server (`make -C golang/mcp build`, then `bin/dev`).
2. Put the sign-in account in `.env` (see `.env.example`):
   ```bash
   MCP_E2E_BASE_URL=https://gitskiff.com
   MCP_E2E_CA_FILE=...           # mkcert root CA, see development.md "Local HTTPS"
   MCP_E2E_LOGIN=devuser       # username or email
   MCP_E2E_PASSWORD=...
   MCP_E2E_TEAM=                 # optional, default API_E2E_TEAM / openai
   MCP_E2E_REPO=                 # optional, default API_E2E_REPO / openai/test-lang-id
   MCP_E2E_SANDBOX_REPO=         # optional: write-test repo, default <MCP_E2E_TEAM>/e2e-sandbox
   ```
   With `API_E2E_TOKEN` set, a PAT is also checked to be rejected by the MCP server.
3. Run:
   ```bash
   bin/integration-test test/integration/mcp    # read-only tools
   MCP_E2E_ALLOW_WRITE=1 bin/integration-test   # also create an issue + comment in the sandbox repo
   ```

Each run registers one OAuth client and authorizes it a few times; the registrations show up under the account's Settings → Applications (unused dynamic clients are cleaned up by `Oauth::DynamicClientCleanupJob`). Registration is rate limited to 20 per hour per IP.

## Notification mail integration tests

`test/integration/mail/*_test.rb` trigger events on a **running** server through API v2, let Sidekiq deliver the mail over SMTP to Mailpit, and read it back through the Mailpit HTTP API. This suite is separate from the API v2 integration tests (own `MAIL_E2E_*` settings, own rake task) and doesn't load Rails either; it is still on the legacy HTTP recipe (conversion pending, see the [plan](integration_test_plan.md)). What each mail looks like for every event is covered by `test/mailers`; this suite checks real delivery (recipients, actor exclusion, HTML + text parts, links, `List-Unsubscribe` headers, the unsubscribe page).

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
   bin/integration-test test/integration/mail    # all
   bin/integration-test --name=/assigned/        # tests matching a pattern
   MAIL_E2E_KEEP=1 bin/integration-test          # keep the mail in Mailpit to inspect it
   MAIL_E2E_TIMEOUT=40 bin/integration-test      # wait longer for delivery (default 20s)
   ```

The actor never gets mail about their own action, so mail goes to another team member, who needs a primary email and email notifications switched on. The tests always write: each one creates `e2e-mail-` tickets / issues and deletes them again, along with the Mailpit messages it read. The unsubscribe test only GETs the confirmation page, because a POST would really unsubscribe the recipient. PR and team-member mails can't be triggered this way (the API is read-only there).
