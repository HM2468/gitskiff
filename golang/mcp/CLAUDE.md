# Codebase Overview

## Module

```
gitskiff.dev/mcp
```

Local-only module (no remote repository); imports resolve inside this repo,
e.g. `gitskiff.dev/mcp/internal/tools`. Shared modules come through
`replace` directives in `go.mod`:

| Import | Directory | Used for |
|--------|-----------|----------|
| `internalauth "gitskiff.dev/internalauth"` | `../auth` | HMAC signing of the `/api/v1/internal` requests (introspection, token exchange) |
| `commonredis "gitskiff.dev/common/redis"` | `../common` | Redis client for the introspection cache |

MCP SDK: `github.com/modelcontextprotocol/go-sdk` (packages `mcp`, `auth`,
`oauthex`). Go 1.26.

Read [README.md](README.md) for what the service does and
[docs/api/mcp_server.md](../../docs/api/mcp_server.md) for the design decisions.

## Build

```bash
make            # -> ./_build/bin/gitskiff-mcp
make test
make lint       # golangci-lint, installed into _build/tools on first use
../lint.sh mcp  # gofmt, go vet, then the same golangci-lint
```

`CGO_ENABLED=0` by default.

golangci-lint is pinned to v2 (`GOLANGCI_LINT_VERSION` in the Makefile)
with this module's own `.golangci.yml`: v1 and the shared v1 config at
`../.golangci.yml` cannot analyse Go 1.26 code. Keep the enabled linters in
step with the shared config.

---

## Architecture

```
cmd/gitskiff-mcp/main.go   flags (-c config, -v), slog logger, wiring, SIGTERM shutdown
internal/
  config/    Config{App, Introspection, Cache, Log}; unknown YAML keys are errors
  oauth/     Verifier.Verify = auth.TokenVerifier (introspection + cache)
  gitskiff/  Client.Do(Request) -> Response | *APIError
  tools/     catalog.go (tool list + input structs), tools.go (registration, mapping)
  server/    server.New -> http.Handler (mux: endpoint, metadata, /healthz)
```

Request path: `auth.RequireBearerToken` → `Verifier.Verify` →
`mcp.StreamableHTTPHandler` (stateful sessions, bound to `TokenInfo.UserID`)
→ tool handler → `gitskiff.Client` (exchanges the MCP token for an API
token, cached) → Rails `/api/v2`.

One `mcp.Server` serves every session; tools hold no per-user state. The
user's token is read per call from `req.Extra.Header` and its scopes from
`req.Extra.TokenInfo`.

---

## Rules

### Rails is the authority
- Never re-implement permission checks. The per-tool scope check only fails
  fast with a readable message; Rails enforces scopes and access again.
- Requests to `/api/v1/internal/*` (introspection, token exchange) are
  signed with `internalauth.SignRequest`. `/api/v2` calls are never signed
  and never carry the MCP token: they use the API token exchanged for the
  calling user's MCP token (`gitskiff/exchange.go`). Never call `/api/v2`
  with a token that is not the user's own exchanged token.
- Exchanged tokens live only in process memory, keyed by the SHA-256 of the
  MCP token; never write them to Redis or logs.

### Path segments
Path segments never need escaping: values that go into the path
(`in:"path"`) are validated with `gitskiff.ValidSegment` (RFC 3986
unreserved characters), so routing never depends on decoded segments.
Anything free-form — file paths, refs, search text — goes into the query
string, which may hold any characters.

### Adding a tool
1. Pick the `/api/v2` endpoint and read its OpenAPI spec in `docs/api/v2/`.
2. Add an input struct in `catalog.go`. Embed `RepoRef` / `TeamRef` /
   `PullRef` / `IssueRef` / `TicketRef` / `Paging` where they fit.
   - `json` names must match the API parameter names exactly.
   - `jsonschema:"..."` is the field description the model reads: list the
     accepted values.
   - Without `omitempty` the field is required in the schema.
   - `in:"path"` for path segments; other fields go to the query (GET) or
     the JSON body (POST / PATCH).
   - Zero values are not sent. Use a pointer when the zero value must be
     sendable (e.g. `assignee_id: 0` to unassign).
3. Add a `tool[Input](Spec{...})` entry: name in snake_case, verb first;
   `Scope` must be the endpoint's `requires_scope`.
4. Update the tool table in `README.md` and the tool list in
   `docs/api/mcp_server.md`.
5. `TestCatalogIsConsistent` checks names, scopes and schema inference.

No delete tools: an agent acting for the user must not destroy data.

### Introspection cache
- Key: `mcp:introspect:` + SHA-256 hex of the token. Raw tokens never reach
  Redis or logs.
- TTL: `introspection.cache_ttl`, capped at the token's `exp`; inactive
  results use `introspection.inactive_cache_ttl`.
- Redis failures degrade to introspecting every request, never to
  rejecting it.
- Rails being unreachable or rejecting the signature is a 500, not a 401:
  a 401 would make clients restart the OAuth flow.

### Config templates
`config/mcp.dev.yml.tmpl` is rendered with unfiltered `envsubst`: keep its
comments free of dollar signs. Add every new key to `mcp.yml.example`,
`mcp.dev.yml.tmpl`, the defaults in `config.go` and `config_test.go`.

### Comments and docs
English only, like the rest of the repository.

---

## Tests

- `internal/server/server_test.go`: end to end with the SDK client against a
  fake Rails that verifies the `/api/v1/internal` signatures with
  `internalauth.VerifyRequest` and requires the exchanged token, unsigned,
  on `/api/v2`.
- `internal/gitskiff`: token exchange caching, renewal, revocation, rejected
  tokens.
- `internal/oauth`: caching, TTL capping, audience / expiry checks, failure
  modes.
- `internal/tools`: input → request mapping, scope logic, catalog
  consistency.
- `internal/config`: the example file and the rendered dev template parse.
- The MCP-facing OAuth surface on the Rails side (repository root, Ruby):
  `test/integration/oauth_discovery_test.rb`, `oauth_authorization_flow_test.rb`,
  `oauth_applications_management_test.rb`, `api/v2/mcp_tokens_test.rb` and
  `api/v1/internal/oauth_test.rb` cover discovery, dynamic registration, the
  authorize + PKCE flow, token exchange and introspection in process
  (`bin/test`). There is no JSON-RPC tool-call suite: `make test` here is what
  covers tool calls. Extend the Ruby files when a change affects the OAuth flow
  or sessions, the Go tests when it changes how tools reach Rails.
