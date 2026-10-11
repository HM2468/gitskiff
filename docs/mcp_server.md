# MCP Server — Technology Selection

Status: **decided** (2026-10-11) — the MCP server is a standalone Go service in `golang/mcp`.

This document records why, so later work (and any future re-evaluation) starts from the same facts. The OAuth side it relies on is described in [api_design.md](api_design.md#oauth-discovery-ai-agents).

---

## Context

Gitskiff lets AI agents (Claude Code, Cursor, VS Code, ...) connect through the [Model Context Protocol](https://modelcontextprotocol.io). The agent is configured with only the server URL, discovers the authorization server, registers itself, and calls tools over **Streamable HTTP** with an OAuth access token bound to the MCP resource (RFC 8707).

Planned tools:

- **Batch 1 (read)**: search repos, read files / directory trees, commit and pull request diffs, list and read tickets, read knowledge base documents.
- **Batch 2 (write)**: create / update tickets, post comments, create pull requests (each needs the matching `write` scope).
- **Never**: any delete operation (consistent with the API, which does not delete repos).

Two candidates were evaluated: a Go service next to `git-gate` / `git-hook` / `git-lfs`, or an endpoint mounted inside the Rails monolith.

---

## Decision

Implement the MCP server in Go (`golang/mcp`, Go 1.26+, official SDK `github.com/modelcontextprotocol/go-sdk`), built by `docker/Dockerfile.golang` like the other Go components. nginx proxies `/mcp` and `/.well-known/oauth-protected-resource` (the MCP resource metadata) to it.

The service is an **OAuth resource server only**. Rails stays the authorization server and the owner of all data and permission rules.

---

## Why Go

### 1. Streamable HTTP needs long-lived connections; Puma does not suit them

Streamable HTTP keeps HTTP connections open in three cases:

| Stream | Purpose |
|--------|---------|
| `GET /mcp` SSE stream (stateful session) | server → client notifications and requests at any time |
| `subscriptions/listen` stream | resource change subscriptions, with a keepalive frame every 15 s |
| POST answered as an SSE stream | progress notifications while a tool runs |

Puma serves each open connection with one thread for its whole lifetime. Production runs `RAILS_MAX_THREADS=2` with `WEB_CONCURRENCY=1` (`docker/rails/puma.rb`). Two connected agents holding a GET stream would therefore occupy every thread and block the Web UI and the API. Raising the thread count only moves the limit: the cost is still one thread per connected agent, shared with Web traffic.

Go serves each connection with a goroutine. Thousands of idle SSE streams are cheap, and they are isolated from Web traffic.

### 2. The Ruby SDK only fits Puma by giving up protocol features

The official Ruby SDK (`mcp` gem, checked at 1.7.0) was reviewed in `lib/mcp/server/transports/streamable_http_transport.rb`:

- **Stateful mode** keeps sessions in process memory. Its own comments say a multi-worker deployment "needs an external event bus to fan notifications out across processes, which is a follow-up". With `WEB_CONCURRENCY > 1`, requests of one session can reach a worker that does not know the session.
- **`stateless: true, enable_json_response: true`** makes every call a plain short POST (GET returns 405, no sessions, no SSE). That fits Puma, but drops:
  - server → client requests: sampling, elicitation (asking the user mid-call), roots;
  - progress notifications during a tool call;
  - resource subscriptions and push notifications.

Batches 1 and 2 would work in stateless mode. But a later feature needing any of the above (long-running operations with progress, asking the user for confirmation before a write, change notifications) would force a move off Rails anyway. Building it in Go now avoids doing the work twice — "one step to the final architecture".

### 3. The Go SDK is the most mature implementation

`modelcontextprotocol/go-sdk` is maintained with Google and closely tracks the specification, including the Streamable HTTP transport and the OAuth resource server pieces. The Ruby SDK is newer and its multi-process story is still open.

### 4. It fits the existing Go component layout

- `golang/auth` already provides the HMAC request signing used by every Go component to call `/api/internal/*`.
- `golang/common/redis` provides the Redis client used for the introspection cache.
- `docker/Dockerfile.golang` already builds Go binaries on `golang:1.26-bookworm`; MCP is one more target.

### 5. Independent operation

- Scales and restarts independently of Rails: an MCP deploy or incident does not touch the Web UI, and a Rails deploy only interrupts in-flight tool calls.
- Long-lived streams can get their own timeouts in nginx (`proxy_buffering off`, long `proxy_read_timeout`) without changing the Rails locations.

---

## Alternative considered: Rails, stateless JSON mode

| Aspect | Go (`golang/mcp`) — chosen | Rails (`mcp` gem, stateless) |
|--------|----------------------------|------------------------------|
| Long-lived SSE / push / elicitation | supported | not supported (one Puma thread per stream) |
| Multi-process | stateless towards Rails; sessions in the Go process | stateful mode broken across workers |
| Data & permissions | through `/api/v2` (HTTP hop) | direct calls to services / Pundit |
| Token validation | introspection + Redis cache (revocation delay ≤ TTL) | in-process, revocation immediate |
| Code size (batch 1) | ~1200–1500 lines Go + small Rails changes | ~400–600 lines Ruby |
| Deployment | extra image target, compose service, nginx routes | one route |
| Tests | Go unit tests with a fake Rails, plus integration runs | existing integration test setup |

Rails is cheaper for batch 1 alone. It was rejected because its ceiling (no long-lived streams) would be hit by the first feature that needs server-initiated messages, and moving later would mean rewriting the server.

---

## Architecture

```mermaid
flowchart LR
    agent["AI agent<br/>Claude Code / Cursor / VS Code"]
    browser["User's browser"]

    subgraph edge["nginx"]
        nginx_mcp["/mcp<br/>/.well-known/oauth-protected-resource"]
        nginx_rails["all other paths"]
    end

    subgraph mcp["golang/mcp (Go)"]
        mcp_meta["Protected resource metadata"]
        mcp_auth["Bearer middleware<br/>401 + WWW-Authenticate"]
        mcp_tools["Tools<br/>read: repos, files, diffs, tickets, KB<br/>write: tickets, comments, PRs"]
    end

    subgraph rails["Rails (Puma)"]
        oauth["Authorization server<br/>/.well-known/oauth-authorization-server<br/>/oauth/register, /oauth/authorize, /oauth/token"]
        introspect["/api/internal/oauth/introspect<br/>HMAC signed"]
        api["/api/v2/*<br/>services, Pundit, token scopes"]
    end

    redis[("Redis<br/>introspection cache, TTL ≤ 60s")]
    pg[("PostgreSQL")]
    gitaly["Gitaly"]

    agent -- "1. discovery, MCP calls" --> nginx_mcp
    agent -- "2. register, token, refresh" --> nginx_rails
    browser -- "3. login + consent" --> nginx_rails

    nginx_mcp --> mcp_meta
    nginx_mcp --> mcp_auth
    nginx_rails --> oauth
    nginx_rails --> api

    mcp_auth -- "4. cache lookup" --> redis
    mcp_auth -- "5. introspect on cache miss" --> introspect
    mcp_auth --> mcp_tools
    mcp_tools -- "6. tool data as the user" --> api

    oauth --> pg
    introspect --> pg
    api --> pg
    api --> gitaly
```

1. The agent calls `/mcp`. Without a valid token it gets `401` pointing at the MCP protected resource metadata, which names Rails as the authorization server.
2. The agent registers itself (RFC 7591), then gets and refreshes tokens from Rails with `resource=<mcp_url>`.
3. The user signs in and approves the agent on the Rails consent page.
4. For each MCP request the Go service looks up the token in the Redis cache.
5. On a cache miss it calls the Rails introspection endpoint (HMAC signed with `golang/auth`) and checks `active`, `aud` and the tool's scope.
6. Tools fetch and change data only through `/api/v2`, so Rails applies the user's permissions. How that call authenticates is open item 1 below.

Go never connects to PostgreSQL or Gitaly.

### Responsibilities

| Concern | Owner |
|---------|-------|
| Authorization server: metadata, dynamic registration, consent, tokens, `resource` binding | Rails (Doorkeeper) |
| MCP protected resource metadata, `401` + `WWW-Authenticate: Bearer resource_metadata="<mcp>/.well-known/oauth-protected-resource"` | Go |
| Token validation: `active`, `aud == mcp_url`, required scope per tool | Go, via Rails introspection |
| Data, permissions (Pundit + token scope), business rules | Rails — Go never reads the database and never duplicates rules |

### Rules

- **No database access from Go.** All data goes through `/api/v2`; ticket dynamic fields, visibility and roles stay in Rails.
- **Introspection cache**: Redis, TTL ≤ 60 s; a revoked token stays usable for at most one TTL. Inactive results may be cached briefly too, to absorb retries with a bad token.
- **Scopes** use the API vocabulary (`repo:read`, `ticket:write`, ...). Each tool declares the scope it needs and checks it against the introspection `scope` before calling Rails; Rails checks again.
- **Tool errors**: Rails `401` / `403` / `404` / `422` map to MCP tool errors with the Rails message; nothing is retried automatically.
- **No delete tools.**

### Rails side (done)

- `POST /api/internal/oauth/introspect` — `Api::Internal::OauthController`, see [api_design.md](api_design.md#internal-api). Returns `active`, `sub`, `user_id`, `username`, `scope`, `client_id`, `aud`, `iat`, `exp`, and touches `last_used_at`.
- `gitskiff.oauth.mcp_url` (`GITSKIFF_MCP_URL`, default `<url>/mcp`) is accepted as an RFC 8707 `resource`.

---

## Open items

1. **How Go calls `/api/v2` on behalf of the user.** MCP tokens are bound to the MCP resource, so `/api/v2` rejects them today (by design). Options:
   - **Signed proxy (preferred)**: Go forwards the user's MCP token together with an HMAC signature (`golang/auth`); `Api::BaseController` accepts MCP-audience tokens only on correctly signed requests. Small Rails change, no new tokens, and a leaked MCP token remains useless against the API directly.
   - **Token exchange (RFC 8693)**: Go exchanges the MCP token for a short-lived API token. A new grant type and token kind; more moving parts.
2. **Session storage across Go replicas.** One replica keeps sessions in memory. Several replicas need sticky routing in nginx (by `Mcp-Session-Id`) or a shared store; decide when scaling beyond one.
3. **Deployment**: `Dockerfile.golang` target, `docker/compose.yml` service, nginx locations for `/mcp` (no buffering, long read timeout) and `/.well-known/oauth-protected-resource`, configuration (Rails base URL, internal token, Redis, MCP public URL).
4. **Client compatibility checks**: Claude Code, Cursor and VS Code against the deployed service (discovery, registration, consent, tool calls, refresh).
