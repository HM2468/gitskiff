# Testing

## How tests run — the contract

1. **One entry point for all Rails tests**: `bin/test` starts the test stack
   and runs every file in `test/integration_plan.rb`, including unit, model,
   service, job, mailer, policy and integration tests, through `bin/rails test`.
   Go test suites run separately.
2. **Test database**: runs use `gitskiff_test`, rebuilt from scratch when
   each run **starts** — drop / create / **migrate** an empty database, then
   load the seed data (`db/seeds/001–006` + `db/seeds/test.rb`: the admin
   user, ticket presets, and the demo base reused from
   `db/seeds/demo/00–02` — the demo team owned by demo-alice, with
   demo-bob / demo-eve / demo-carol / demo-dave / demo-jenkins as manager /
   maintainer / developer / member / contractor — plus the test extras, one
   OAuth app per user and cleared `need_change_password` flags). After
   the run the
   database is **left in place**: integration cases are non-transactional,
   so every row they wrote stays for tracing and confirming results
   (`bin/rails runner` / psql against `gitskiff_test`) until the next run's
   rebuild cleans it.
3. **Dependencies come from `Procfile.test`**: internal-API stub (9999),
   integration gitaly (9998, own storage `tmp/integration_repositories` +
   own hooks tree), http-gate (9996) and ssh-gate (9994), lfsd (9995),
   throwaway minio (9100), and nginx (9993 HTTP / 9992 SSH: the production
   gateway config in the production image, the entry point of the
   git-client cases in `test/integration/git/` and `test/integration/nginx/`).
   Nothing is started by hand; the only server the test process runs itself
   is the in-process Rails app (9997) the gates authorize against.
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
   including the `--rm` minio and nginx containers. Nothing outlives the run.

```bash
bin/test                                          # everything: rebuild DB + all tests
bin/test test/integration/api/v2/users_test.rb    # one file
bin/test test/models test/services                # a selection
bin/test --name=/events/                           # minitest args pass through
```

`bin/test` starts `Procfile.test` with foreman and passes the
arguments to `bin/rails test` as `TEST_ARGS`. A bare `bin/rails test …`
also runs integration files — they need the stack's gitaly, so without it
they skip with a pointer to `bin/test` (a bare run also skips
the DB rebuild, so it keeps whatever `gitskiff_test` last held; migrate it
first when there are pending migrations).

| Suite | Location | Status |
|-------|----------|--------|
| Unit / mailer | `test/models`, `test/services`, `test/jobs`, `test/mailers`, … | runs |
| API v2 integration | `test/integration/api/v2/` | all files converted to the in-process recipe; every case runs ([plan](integration_test_plan.md)) |
| Notification mail integration | `test/integration/mail/notification_mails_test.rb` | converted: in-process requests + `IntegrationTests::MailInbox` |
| MCP | `test/integration/oauth_discovery_test.rb`, `test/integration/api/v2/mcp_tokens_test.rb`, `test/integration/api/v1/internal/oauth_test.rb`, `test/integration/oauth_authorization_flow_test.rb` | converted; the Go tool-call surface is covered by `make -C golang/mcp test` |
| API v2 spec check | `docs/api_v2/` | `bin/rails api:docs:check` (needs nothing) |

The full tree runs green through `bin/test` with zero skips —
the legacy `*_E2E_*` out-of-process suites (api / mcp / mail, plus their
helper modules and env configuration) are gone.

Feature-level coverage (which feature is tested where, and the gaps) is
tracked in [features.md](features.md); `bin/rails features:check` verifies it
names every planned test file and every API v2 operation.

Notification mail previews (every event template, rendered through the real presenters) are at http://gitskiff.test/rails/mailers in development.

## API v2 integration tests

`test/integration/api/v2/*_test.rb` exercise the API in-process against the rebuilt test database and validate every response against the bundled OpenAPI document. Data is built just-in-time per case through `IntegrationTests::Fixtures` (repos, commits, refs, PRs, releases, wiki, KB, tickets) on the seeded demo base — no `*_E2E_*` env configuration exists anymore ([plan](integration_test_plan.md)).

```bash
bin/test test/integration/api/v2    # this directory (whole tree: bare bin/test)
bin/test --name=/events/            # tests matching a pattern
```

## MCP server integration tests

The MCP-facing OAuth surface — discovery from the 401 challenge, dynamic client registration, sign-in, consent, the code + PKCE exchange and the token exchange / audience-separation rules — is covered in-process by `test/integration/oauth_discovery_test.rb`, `test/integration/oauth_authorization_flow_test.rb`, `test/integration/api/v1/internal/oauth_test.rb` and `test/integration/api/v2/mcp_tokens_test.rb`. The JSON-RPC tool-call suite was dropped: `/mcp` is served by the Go binary behind nginx, and every tool call is an API v2 request already covered by the api suite; Go unit tests live in `golang/mcp` (`make -C golang/mcp test`).

## Notification mail integration tests

`test/integration/mail/notification_mails_test.rb` triggers events through in-process API requests and asserts on `ActionMailer::Base.deliveries` (Sidekiq inline; helpers in `test/support/integration/mail_inbox.rb`) — no SMTP → Mailpit → HTTP round trip. What each mail looks like for every event is covered by `test/mailers`.

1. Start the dev stack with `bin/dev`: it runs Mailpit (SMTP `localhost:1025`, UI and API at http://localhost:8025) and Sidekiq. `.env` must point SMTP at it: `SMTP_ADDRESS=localhost`, `SMTP_PORT=1025`, `SMTP_AUTHENTICATION=none`.
The actor never gets mail about their own action, so mail goes to another team member, who needs a primary email and email notifications switched on. The unsubscribe test only GETs the confirmation page, because a POST would really unsubscribe the recipient.
