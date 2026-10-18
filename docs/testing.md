# Testing

| Suite | Location | Command | Needs |
|-------|----------|---------|-------|
| Unit / integration | `test/models`, `test/services`, `test/integration`, `test/mailers` | `bin/rails test` | test database |
| API v2 spec check | `docs/api_v2/` | `bin/rails api:docs:check` | nothing |
| API v2 integration | `test/integration/api/v2/` | `bin/integration-test` | Redis (everything else is started) |
| Notification mail integration | `test/integration/mail/` | `INTEGRATION_TASK=mail:integration bin/integration-test` | same |
| MCP server integration | `test/integration/mcp/` | `INTEGRATION_TASK=mcp:integration bin/integration-test` | same |

The three integration suites are being converted from plain HTTP clients to in-process `ActionDispatch::IntegrationTest`s ([plan](integration_test_plan.md)). `bin/integration-test` runs them the Procfile.dev way: `Procfile.test` starts every dependency (internal-API stub, integration gitaly with its own storage and hooks tree, minio), `bin/gen-secrets` shares the stack secrets, then the suite rake task rebuilds `gitskiff_test`, loads the base seed (four users + `e2e-team`) and runs. The bare rake tasks (`bin/rails api:integration` etc.) do the same but start the stub and gitaly themselves. Converted files run fully in-process; not-yet-converted files keep the legacy HTTP recipe and skip unless their `*_E2E_*` environment variables are set. A plain `bin/rails test` picks the files up too, but every suite case skips itself — the suites need the prepared database.

## Unit and integration tests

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
   bin/integration-test                                                  # all (Procfile.test stack)
   TEST=test/integration/api/v2/users_test.rb bin/integration-test       # one file
   bin/rails api:integration                                             # same, bare rake
   bin/rails api:integration TESTOPTS=-v                                 # per-test names and timing
   bin/rails api:integration TESTOPTS="--name=/events/"                  # tests matching a pattern
   API_E2E_ALLOW_WRITE=1 bin/rails api:integration                       # legacy files: also run the write tests
   ```

Legacy files are GET-only. Write calls are skipped unless `API_E2E_ALLOW_WRITE=1` (the token then also needs the write scopes). Issue / wiki write tests run in the sandbox repo, which is created through `POST /namespaces/{namespace_path}/repos` on first use and reused afterwards — the API can't delete repos, so remove it in the Web UI if needed. Pull request write tests open PRs in the sandbox repo from `API_E2E_PR_SOURCE_BRANCH` into its default branch and close them again (the API can't delete PRs or create commits, so push that branch once, with at least one commit the default branch doesn't have; the tests skip until it exists). Don't use `bin/rails test` for these: without the rake entry point, which sets the suite flag, every case is skipped.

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
   bin/rails mcp:integration                          # read-only tools
   bin/rails mcp:integration TESTOPTS=-v              # per-test names and timing
   MCP_E2E_ALLOW_WRITE=1 bin/rails mcp:integration    # also create an issue + comment in the sandbox repo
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
   bin/rails mail:integration                                            # all
   TEST=test/integration/mail/notification_mails_test.rb bin/rails mail:integration  # one file
   bin/rails mail:integration TESTOPTS=-v                                # per-test names and timing
   bin/rails mail:integration TESTOPTS="--name=/assigned/"               # tests matching a pattern
   MAIL_E2E_KEEP=1 bin/rails mail:integration                            # keep the mail in Mailpit to inspect it
   MAIL_E2E_TIMEOUT=40 bin/rails mail:integration                        # wait longer for delivery (default 20s)
   ```

The actor never gets mail about their own action, so mail goes to another team member, who needs a primary email and email notifications switched on. The tests always write: each one creates `e2e-mail-` tickets / issues and deletes them again, along with the Mailpit messages it read. The unsubscribe test only GETs the confirmation page, because a POST would really unsubscribe the recipient. PR and team-member mails can't be triggered this way (the API is read-only there).
