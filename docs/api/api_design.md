# API Design

GitSkiff exposes two HTTP APIs, both plain Rails controllers inside the monolith, isolated from each other by path, base controller and credentials:

| API | Path | Routes | Callers | Auth |
|-----|------|--------|---------|------|
| Public REST API v2 | `/api/v2/*` | `config/routes/api_v2.rb` | users' scripts, integrations, CLI tools, AI agents, the MCP service on a user's behalf | PAT / API-audience OAuth2 token (token only) |
| Machine API v1 | `/api/v1/*` | `config/routes/api_v1.rb` | Gitskiff's own services; later, external systems a team configures (CI reporting, inbound webhooks) | a machine credential per area, never PAT / OAuth / session |

- **v2 is the open API**: a documented, stable contract for users and third parties. It accepts nothing but user tokens — no internal signature, no MCP-audience tokens, no integration credentials.
- **v1 is the machine API**: service-to-service calls (`/api/v1/internal/*`, HMAC signed) and, as they are implemented, CI run callbacks and every other inbound webhook endpoint (`/api/v1/hooks/*`). It is not in the OpenAPI document.
- New machine-to-machine or provider-callback endpoints go into v1, never into v2.

## Rules that always apply

`/api/v2/*` is the public open API for users and integrations: PAT / API-audience OAuth tokens only, no internal signature, no MCP-audience tokens (the MCP service exchanges them via `/api/v1/internal/oauth/exchange`). `/api/v1/*` is the machine API, isolated from v2: `/api/v1/internal/*` is HMAC-signed for git-gate / git-hook / Gitaly / MCP, and every machine-to-machine or inbound webhook endpoint (CI reporting, provider callbacks) goes into v1, never v2. v1 never accepts PATs, OAuth tokens or sessions.

Every API v2 change must, in the same change:
- update the OpenAPI spec in `docs/api/v2/`, then run `bin/rails api:docs:check`;
- add or update its integration tests in `test/integration/api/v2/` (run with `bin/test`, which runs `bin/rails test` on the rebuilt `gitskiff_test` with the `Procfile.test` dependency stack).

**Token scope parity — PAT and OAuth application scope options must always be identical, and together they must cover every authenticated API v2 endpoint.** The vocabulary lives in one place: `PersonalAccessToken::RESOURCES × ACCESS_LEVELS`. It is enforced structurally: both token UIs render `shared/_scope_matrix` from that constant; the Doorkeeper scope list (`config/initializers/doorkeeper.rb`) mirrors it verbatim with a model test asserting the match (`OauthAccessTokenTest`); every authenticated v2 endpoint declares its scope via `requires_scope` (directly or via a shared concern — undeclared actions are denied to tokens). Adding an endpoint or resource family updates, in the same change: `RESOURCES`, the Doorkeeper list, the `profiles.access_tokens.*` scope locales, the OpenAPI security scopes, and the `requires_scope` declarations.

## Design decisions

- **Plain Rails controllers, not Grape.** The API lives under `app/controllers/api/` as namespaced controllers on `ActionController::API`. Grape would add a second stack next to Rails — its own routing DSL, params validation, auth helpers, error handling and entity layer — which the Web controllers could not share, and which has to be kept compatible across every Rails upgrade. With Rails controllers the API reuses the same routes file conventions, models, services, Pundit policies, `PageSizes` pagination and test tooling as the Web UI, and an endpoint is only a thin reshaping of what the Web already does.
- **Alba 3.x serializers**, shared by Web and API: small, dependency-light, a plain DSL, traits for summary vs detail.
- **Hand-written OpenAPI spec**, not generated. Generators such as rswag derive the spec from RSpec request specs (the project uses Minitest); a hand-written spec plus `api:docs:check` and integration-test schema validation keeps it accurate without that coupling.

Considered and not adopted:

| Option | Reason |
|--------|--------|
| Grape | Separate routing / auth / error stack beside Rails, no sharing with Web controllers, Rails-upgrade risk |
| rswag / spec generators | Tied to RSpec; hand-written spec + `api:docs:check` + integration-test schema validation covers it |
| Blueprinter | No gain over Alba |
| Panko | Performance-oriented; no measured bottleneck |
| jsonapi-serializer | Not JSON:API-first; format too heavy |
| committee-rails | integration tests already validate responses against the spec |

---

## Public API v2

### Layering

```
ActionController::API
└── Api::BaseController          # version-independent: token auth, PAT scopes,
    │                            #   error body, pagination headers, rescue_from
    └── Api::V2::BaseController  # version layer: serializer lookup, render helpers
        ├── Api::V2::UsersController, NamespacesController, ReposController, PullRequestsController
        ├── Api::V2::Repos::*          # branches, tags, commits, compare, releases, members,
        │                              #   issues, issue comments, attachments
        ├── Api::V2::PullRequests::*   # comments, reviews
        └── Api::V2::Teams::*          # tickets, ticket meta, sprints, knowledge base
```

- `app/controllers/api/base_controller.rb` — anything a future v3 inherits unchanged.
- `app/controllers/api/v2/base_controller.rb` — `serialize`, `serializer_for`, `render_resource`, `render_created`, `render_collection`, `render_page`, `render_service_error`, `invalid_enum`.
- `app/controllers/concerns/api/v2/` — resource loaders shared by controllers: `NamespaceScoped`, `RepoScoped`, `TeamScoped`, `KbScoped`, `TicketWritable`.

### URL structure

Everything hangs off a namespace (a user or a team path), plus the token owner:

```
/api/v2/user[/tickets|/pull_requests|/events]           token owner
/api/v2/namespaces[/{namespace_path}[/repos]]           user + team namespaces
/api/v2/namespaces/{namespace_path}/repos/{repo_path}/  repo content: tree, contents, refs,
    branches, tags, commits, compare, releases, members, pulls, issues, attachments
/api/v2/teams/{team_namespace}/                         team content: tickets, ticket meta,
    sprints, kb
/api/v2/openapi.json                                    spec (public)
```

- `format: false` — repo names and refs may contain dots; branch / tag names and file paths go in the **query string**, never as extra path segments.
- Unknown paths hit `routing_errors#show` (last route) and get the JSON `not_found` body.

### Scope of the API

- **Exposed read/write**: resource content — repos (content, branches, tags, commits, releases), pull requests, tickets, repo issues and comments, team knowledge bases, sprints.
- **Read-only**: team configuration (ticket types, fields, states, priorities, labels), team members and repo members (each row carries its role).
- **Web only**: team settings, repo settings, profile settings, member management (add / remove / block), repo deletion.
- Ticket / KB `PATCH` and `DELETE` are author-only, and deletes are hard deletes.

### Authentication

Token only — no cookie session (`ActionController::API` has no CSRF protection) and no `?access_token=` query parameter (it would leak into proxy logs and `Referer`).

Accepted headers: `Authorization: Bearer <token>`, `Authorization: token <token>`, `Authorization: Basic` (token as password), `Private-Token`. The token is tried in order as:

1. **Personal access token** — `PersonalAccessToken.authenticate` (`gsk_` prefix, stored as a SHA-256 digest, optional expiry, revocable; `last_used_at` touched)
2. **OAuth access token** — Doorkeeper (`OauthAccessToken.authenticate`; authorization code + PKCE, `gso_` prefix, stored hashed, 1 h lifetime with rotating refresh tokens), for applications flagged `oauth_user?`. Only tokens issued for the API are accepted: tokens are bound to the RFC 8707 `resource` of their authorization request (`OauthResources`), none or `<url>/api/v2` means the API (and git over HTTP), `gitskiff.oauth.mcp_url` the MCP service. MCP tokens (`OauthAccessToken#for_mcp?`) are never accepted, signed or not: the MCP service exchanges them for short-lived API tokens first (`POST /api/v1/internal/oauth/exchange`, see Machine API v1), so a leaked MCP token stays useless against the API directly. Scopes are enforced the same way for PATs and OAuth tokens.

Missing / invalid token → `401 unauthorized` with `WWW-Authenticate: Bearer realm="Gitskiff", resource_metadata="<url>/.well-known/oauth-protected-resource/api/v2"`.

### OAuth discovery (AI agents)

An agent configured with only the server URL connects without a pre-registered client:

| Endpoint | Spec | Controller |
|----------|------|------------|
| `GET /.well-known/oauth-protected-resource/api/v2` | RFC 9728 protected resource metadata of the API | `OauthMetadataController#protected_resource` |
| `GET /.well-known/oauth-authorization-server` | RFC 8414 authorization server metadata | `OauthMetadataController#authorization_server` |
| `POST /oauth/register` | RFC 7591 dynamic client registration | `OauthRegistrationsController#create` |

Registration only creates public clients (`token_endpoint_auth_method: none`, `dynamically_registered`, no owner); redirect URIs must be https, http on a loopback host, or a native app scheme; the client name is reduced to letters, digits and a few separators (it shows on the consent page and in the authorization email); 20 registrations per IP and hour. The consent page flags these clients as unverified, and `Oauth::DynamicClientCleanupJob` removes them once unused for `gitskiff.oauth.dynamic_client_retention_days`. An authorization request for an unknown `resource` fails with `invalid_target`.

### Token scopes

PATs and OAuth tokens share one scope vocabulary (`ScopedToken`; the Doorkeeper scope list in `config/initializers/doorkeeper.rb` mirrors it). Scopes are `resource:access` with `PersonalAccessToken::RESOURCES` = `user repo pull_request ticket team attachment` and access `read` < `write` (`write` implies `read`). Team-level resources (knowledge bases, sprints, team members) share `team`; repo members fall under `repo`. Nested attachment endpoints (release / issue / ticket / KB-doc attachments, via the `Api::V2::Attachable` concern) use `attachment`; the repo-level generic attachments (`repos/attachments`) ride `repo:write`.

**Parity rule — the two token families must be interchangeable.** PATs and OAuth applications are offered exactly the same scope choices, and together those choices cover every authenticated API v2 endpoint. The guarantee is structural, not procedural:

- Both token UIs render `shared/_scope_matrix`, which iterates `PersonalAccessToken::RESOURCES × ACCESS_LEVELS` — one constant drives both forms.
- The Doorkeeper list (`default_scopes` + `optional_scopes`) must list every `RESOURCES × ACCESS_LEVELS` pair verbatim; `OauthAccessTokenTest` asserts the match (app constants cannot be autoloaded from the initializer, so the mirror is manual and the test is the guard).
- Every authenticated v2 endpoint declares its scope via `requires_scope` (directly or through a shared concern); only the public `openapi.json` and the catch-all routing-error handler are unscoped.

Adding an endpoint or resource family means updating, in the same change: `RESOURCES`, the Doorkeeper scope list, the `profiles.access_tokens.*` scope locales, and the OpenAPI security scopes — plus a `requires_scope` declaration on the new endpoints.

```ruby
requires_scope 'ticket:read'
requires_scope 'ticket:write', only: %i[create update destroy]
```

- Enforced for PAT and OAuth requests (`enforce_scope!`). An action **without** a declaration is denied to tokens, so new endpoints are closed by default.
- Failure → `403 insufficient_scope` with `details.required_scope`.
- A new resource family needs a new entry in `RESOURCES` (+ `profiles.access_tokens.*` locales) and in the Doorkeeper list.

### Authorization

A request needs the token scope **and** the owner's normal Web permissions (Pundit policies, `can?`):

- Resource the user cannot read → `404` (existence is never leaked). The scoping concerns load the parent (`@namespace`, `@repo`, `@team`) and answer 404 for hidden ones.
- Readable but action not allowed → `403 forbidden` (e.g. `authorize_repo!(:update)`).

### Reuse of Web logic

Endpoints call the same services, policies and scopes as the Web controllers and only reshape the response — e.g. `Tickets::DashboardListService`, `Tickets::CreateService` / `UpdateService` / `DestroyService`, `TeamPolicy::Scope`. If Web logic is wrong, fix the shared service. Failed `ServiceResponse`s map onto the API error body through `render_service_error`.

### Responses

- **Single resource**: the serialized object, no envelope. `201 Created` responses set `Location` to the new resource's API URL.
- **Collections**: a plain JSON array; pagination metadata goes in headers.
- **Times**: ISO 8601 in UTC, e.g. `2026-11-16T07:35:51Z` (`Alba.backend = :active_support`; the server runs in UTC, clients convert to their own zone). Calendar dates carry no zone: sprint start/end are `YYYY-MM-DD`; ticket date / datetime field values are the day's UTC midnight (e.g. `2026-11-16T00:00:00Z`) — read the date part, do not convert it.

### Pagination

`paginate` (Kaminari) reads `page` (≥ 1) and `per_page`, clamped by `PageSizes.clamp_per_page` into `[1, PAGE_SIZE_MAX]` (100), default `PAGE_SIZE_LG` (20). Headers:

```
Link: <...?page=3>; rel="next", <...?page=9>; rel="last", <...?page=1>; rel="first"
X-Total-Count: 173
X-Total-Pages: 9
```

### Errors

One body for every error, every version:

```json
{ "error": { "code": "not_found", "message": "Resource not found", "details": {} } }
```

| Status | `code` | Raised by |
|--------|--------|-----------|
| 400 | `bad_request` | `render_error` |
| 401 | `unauthorized` | missing / invalid token |
| 403 | `forbidden` / `insufficient_scope` | Pundit, `forbidden`, scope check |
| 404 | `not_found` | `RecordNotFound`, hidden resources, unknown routes |
| 409 | `conflict` | `render_error` |
| 422 | `validation_failed` | `validation_failed`, `ParameterMissing`, `invalid_enum` (enum params are never silently ignored) |
| 500 | `internal_error` | any other exception; message never echoed (development re-raises) |

### Serializers

- Flat in `app/serializers/` (`{Name}Serializer`, `include Alba::Resource`), shared by Web and all API versions.
- Summary vs detail via Alba traits: `render_resource(ticket, as: :ticket, with_traits: :detail)`.
- Serializer params always carry `current_user` and `base_url`; controllers add preloaded lookups through `context:`.
- No queries in serializers — controllers preload (`includes(*LIST_INCLUDES)`).
- Versioning: `serializer_for(name)` resolves `"#{Name}Serializer"`; a future v3 overrides it to look up `V3::XxxSerializer` first, so only breaking changes need a new class.

### OpenAPI document

The spec is hand-written (AI-assisted) and changes in the same commit as the code — no generator gem.

```
docs/api/v2/
  openapi.yaml                 info, security, tags, shared headers
  components/parameters.yaml   name => parameter
  components/responses.yaml    Unauthorized / Forbidden / NotFound / ValidationFailed ...
  components/schemas/*.yaml    one file per resource area
  paths/*.yaml                 one file per tag (user, namespaces, repos, pulls, repo_issues, tickets, ...)
```

- `OpenapiDocument` (`app/lib/openapi_document.rb`) merges the files into one OpenAPI 3.1 document, cached per version by source mtime. All `$ref`s are document-internal, so bundling is a plain merge; duplicate keys raise.
- `GET /api/v2/openapi.json` serves it without authentication (ETag, `servers` set to the request host). The user home "API docs" page renders it with Swagger UI.
- `OpenapiDocument::Checker` (`bin/rails api:docs:check`) fails on undocumented or unrouted operations, `x-required-scope` ≠ `requires_scope`, unresolved `$ref`s and path-parameter mistakes. `bin/rails api:docs:bundle` writes `tmp/openapi/v2.json`.

Authoring rules:

- Any API change (route, param, response field, error, scope) **updates the YAML in the same change**.
- Each operation: one `tags` entry (drives the docs flyout menu), `x-required-scope` equal to the controller's `requires_scope`, all params with enum / default, and every error the action can return (`$ref` the shared responses).
- Path parameters are declared on **each operation**, never in a path-item-level `parameters:` block (Swagger UI try-it-out leaves those unfilled and sends the raw `{template}`); reusable ones live in `components/parameters.yaml` (`NamespacePath`, `RepoPath`, `PullIid`, `IssueIdent`, `CommentId`, ...).
- `$ref` only document-internal (`#/components/...`); keys must be unique across files.
- Schemas describe what the serializer actually emits — derive them from the serializer, not from the model.
- After editing API routes / controllers or the spec, run `bin/rails api:docs:check`.
- Verify behavior by calling the endpoint (integration tests), not just by reading the spec.

### Tests

- `test/integration/api/v2/openapi_spec_test.rb` keeps spec, routes and scopes in sync.
- `test/integration/api/v2/` exercises the API in-process against a freshly rebuilt test database and validates every response body against the bundled spec. How to run: [testing.md](../testing/testing.md#api-v2-integration-tests).

Integration test rules (target state — files are being converted, see [integration_test_plan.md](../testing/integration_test_plan.md)):

- One file per tag, subclassing `IntegrationTests::TestCase` (`test/support/integration/`). Run with `bin/test` (all tests: `TEST_ARGS` empty) or `bin/test test/integration/api/v2/namespaces_test.rb` (one file) — the wrapper starts the `Procfile.test` stack, rebuilds `gitskiff_test` and runs the standard `bin/rails test`. A bare `bin/rails test` also loads the files, but without the stack's gitaly every case skips with a pointer.
- In-process requests; data comes from the base seed (four users + `demo-team`) and just-in-time builders (`IntegrationTests::Fixtures`), never from leftover local data. Don't hardcode ids, titles or counts — derive them from earlier responses.
- Every endpoint test calls `assert_matches_spec(resp, :get, '/path/{template}')`, which validates the body against the bundled OpenAPI document (json_schemer, `$ref`s resolved), for success and error responses. Also use `assert_status`, `assert_error(resp, status, code)` and `assert_paginated`.
- Legacy, until a file is converted: plain HTTP against `API_E2E_BASE_URL` with the PAT in `API_E2E_TOKEN` from the gitignored `.env` (never commit a token; `.env.example.dev` holds placeholders only), GET-only unless `API_E2E_ALLOW_WRITE=1`, fixtures via `ApiE2E::Config` that `skip` when unset.
- New or changed endpoints ship with their integration tests in the same change.

### Implementation rules

Checklist for every new or changed v2 endpoint (the sections above explain the mechanisms):

- **Scope**: resource content is exposed for read/write — the current user, repos (content, branches, tags, commits, releases), pull requests, tickets, and team-level resources (knowledge bases, sprints, ...); team members and repo members are exposed read-only (see below). Configuration surfaces are **not** writable: team settings (ticket types / fields / states / priorities / labels are read-only), repo settings and profile settings stay Web-only.
- **Merging stays behind `PullRequests::MergeService`**: an API (or MCP) merge endpoint, if one is ever added, must call that service, which enforces branch protection, reviews and the CI/CD required-checks gate (`PullRequests::CheckGate`); never merge through Gitaly directly.
- **Members are read-only**: team members and repo members can only be listed via the API, and every member row must include the member's role (team: the `team_roles` role; repo: `access_level`). Adding / removing / blocking members is **Web UI only** — never expose those as API endpoints.
- **PAT resources**: each new resource family needs a PAT scope — add it to `PersonalAccessToken::RESOURCES` (+ `profiles.access_tokens.resources.*` / `resource_hints.*` locales) before declaring `requires_scope` for it. Team-level resources (knowledge bases, sprints, team members, ...) share one `team` scope (`team:read` / `team:write`); repo members fall under `repo`.
- **Controllers**: `app/controllers/api/v2/**`, inheriting `Api::V2::BaseController` (serializer lookup + `render_resource` / `render_collection` / `render_page`) → `Api::BaseController` (token auth, scopes, errors, pagination headers).
- **Reuse, don't re-implement**: an endpoint must call the same service / policy / scope the Web controller uses (e.g. `Tickets::ListService#user_tickets`, `TeamPolicy::Scope`) and only reshape the response body. If the Web logic is wrong, fix it in the shared service so both sides benefit.
- **Auth**: token only (PAT `gsk_...` via `Authorization: Bearer`, OAuth2). No cookie sessions, no `?access_token=`.
- **Scopes**: every action must be declared with `requires_scope 'resource:read|write', only: ...` — undeclared actions are denied to PATs. `write` implies `read`.
- **Permissions**: token scope AND the owner's Web permissions. Unreadable resources → `404` (never leak existence); readable but not writable → `403`.
- **Errors**: always `{ error: { code, message, details } }` via `render_error` / `validation_failed` / `not_found` / `forbidden` — never render ad-hoc error JSON. Invalid enum params → `422 validation_failed` (don't silently ignore them).
- **Lists**: plain JSON array + `Link` / `X-Total-Count` / `X-Total-Pages` headers; `page` / `per_page` clamped by `PageSizes` (coding_rules/general.md §G5).
- **Serializers**: flat in `app/serializers/`, shared by Web and all API versions (no `app/serializers/api/v2/`). Summary vs detail via Alba traits (`with_traits: :detail`); only a breaking change gets a `V3::XxxSerializer` override (resolved by `serializer_for`). Times are ISO 8601 (`Alba.backend = :active_support`, `config/initializers/alba.rb`).
- Alba 3 auto-detects AR relations/arrays as collections — no `.to_a` needed. Block attributes: `attribute(:x) { |o| o.x }` or `attributes :x` for plain delegation.

---

## Machine API v1

```
ActionController::API
└── Api::V1::BaseController              # machine API base: locale forced to en, no user token auth
    ├── Api::V1::Internal::BaseController # HMAC signature (InternalSignature)
    │   └── authorize / gitaly / hooks / keys / misc / oauth / routes
    └── Api::V1::Hooks::BaseController    # inbound webhooks: raw body <= 64 KB (413), no params wrapping,
        └── cicd_runs                     #   Api::ErrorRendering error body, per-controller credential
```

`Api::ErrorRendering` (`app/controllers/concerns/api/error_rendering.rb`) holds the error body helpers (`render_api_error`, `render_error`, `not_found`, `validation_failed`, `internal_error`, ...) that `Api::BaseController` (v2) and the v1 hooks share, so v1 never inherits v2's token authentication.

| Area | Path | Callers | Credential | Status |
|------|------|---------|------------|--------|
| Internal | `/api/v1/internal/*` | git-gate, git-hook, Gitaly, lfsd admin, MCP service | HMAC request signature, shared `internal_token` | implemented |
| CI run callbacks | `/api/v1/hooks/cicd/runs/{run_id}` | the external CI build started by one Gitskiff trigger | per-trigger callback token (`Authorization: Bearer`), stored as a SHA-256 digest on the main run and void once the run is terminal; writes only that run and its child checks | implemented (`Api::V1::Hooks::CicdRunsController`), see [cicd_design.md](../design/cicd_design.md#8-receiving-callback-webhook) |
| Inbound webhooks | `/api/v1/hooks/{provider}/{inbound_token}` | provider-native webhooks (CI, later IM callbacks) | provider signature verified on the raw body (`webhook_secret`) | planned |

Rules for every hook: the routing token in the path never authenticates on its own; credentials are compared with `secure_compare`; an unknown, disabled or out-of-scope target answers `404`; webhooks verify the signature on the original bytes before parsing, deduplicate by delivery id, persist and answer `202`, then process asynchronously. (provider-native webhooks; a CI run callback is authenticated by its token and applied synchronously). Errors use the v2 error body (`{ "error": { "code", "message", "details" } }`).

### Internal endpoints

Machine-to-machine endpoints for the Go components and Gitaly. They never accept PATs, OAuth or sessions as credentials (OAuth introspection and exchange receive a token only as the value to check).

| Area | Endpoints | Used by |
|------|-----------|---------|
| Git access checks | `authorize/access`, `authorize/raw` | git-gate (SSH / HTTP, including Git LFS) |
| Push hooks | `allowed`, `pre_receive`, `post_receive` | Gitaly hook manager (real pushes and Web operations such as merge / revert / online edit) |
| Hook policies | `authorize/hook`, `authorize/hkupdate` | git-hook |
| SSH keys | `authorized_keys`, `discover` | ssh-gate |
| Health | `check` | gates |
| OAuth introspection, token exchange | `oauth/introspect`, `oauth/exchange` | MCP service (`golang/mcp`) |

Also routed but with no caller in `golang/` today: `authorize/subversion`, `authorize/user_can_push_branches`, `check-blob-block`, `route/*owner/:repo`, `subversion/route/*owner/:repo`, `validate/users/:user_id`, `codes`, `verbose`, `discover_key`.

`Api::V1::Internal::BaseController` requires on every request (checks in the `InternalSignature` concern; API v2 never uses it):

- `X-Internal-Timestamp` within ±5 minutes (`CLOCK_SKEW`),
- `X-Internal-Nonce` not seen before (claimed in Redis via `Rails.cache` `unless_exist`, TTL 2 × skew),
- `X-Internal-Signature` = HMAC-SHA256 over method + path + timestamp + nonce + body with `Settings.gitskiff.internal_token` (`Gitskiff::Auth::InternalSigner`; the Go side signs with the shared `golang/auth` package).

`POST oauth/introspect` (`Api::V1::Internal::OauthController`) takes `{ token, resource? }` and answers in RFC 7662 form: `{ active: true, token_type, sub, user_id, username, scope, client_id, aud, iat, exp }` (`aud` is the token's `resource`, `<url>/api/v2` when unset; `scope` space-separated), or `{ active: false }` with `200` for an unknown, expired or revoked token, an inactive user, a non-user application, or — when `resource` is given — a different audience. It touches `last_used_at`, so MCP use keeps dynamic clients from being cleaned up.

`POST oauth/exchange` (RFC 8693) takes `{ subject_token }`, an MCP-audience token, and issues a new API-audience access token for the same user, application and scopes: `{ access_token, issued_token_type: "urn:ietf:params:oauth:token-type:access_token", token_type: "Bearer", expires_in, scope }`. Its lifetime is 5 minutes (`EXCHANGED_TOKEN_TTL`), capped by the subject token's remaining lifetime; it has no refresh token. An unknown, expired or revoked subject, an inactive user, a non-user application or a token that is not MCP-audience → `400 { "error": "invalid_grant" }`. The MCP service caches the exchanged token in memory per subject token and renews it shortly before expiry, so API v2 sees an ordinary OAuth client; a leaked MCP token stays useless without the internal secret that signs the exchange.

Any signature failure → `403`. Errors are `{ "message": "..." }`; `GitApi::*` service results (`{ result:, message:, ... }`, `result == 0` = success) render through `render_git_api_result`. Locale is forced to `en`. The internal API is not part of the OpenAPI document.
