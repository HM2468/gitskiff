# MCP Server — Technology Selection

Status: **decided** (2026-10-11) — the MCP server is a standalone Go service in `golang/mcp`.

This document records why, so later work (and any future re-evaluation) starts from the same facts. The OAuth side it relies on is described in [api_design.md](api_design.md#oauth-discovery-ai-agents).

---

## Context

Gitskiff lets AI agents (Claude Code, Cursor, VS Code, ...) connect through the [Model Context Protocol](https://modelcontextprotocol.io). The agent is configured with only the server URL, discovers the authorization server, registers itself, and calls tools over **Streamable HTTP** with an OAuth access token bound to the MCP resource (RFC 8707).

Planned tools:

- **Batch 1 (read)**: search repos, read files / directory trees, commit and pull request diffs, list and read tickets, read knowledge base documents.
- **Batch 2 (write)**: create / update tickets, post comments, create pull requests (each needs the matching `write` scope).
- **Batch 3 (done)**: edit pull requests, issues and comments; branches, tags, releases and commits; repository wiki; sprints; knowledge base folders and documents. Attachment upload and download stay out (binary / multipart bodies).
- **Never**: any delete operation (consistent with the API, which does not delete repos).

Two candidates were evaluated: a Go service next to `git-gate` / `git-hook` / `git-lfs`, or an endpoint mounted inside the Rails monolith.

---

## How MCP works

MCP is JSON-RPC 2.0 over HTTP. Three parties are involved:

- **LLM**: only decides whether to call a tool, which one, and with what arguments. It never talks to the network itself.
- **MCP client**: built into Claude Code / Cursor / VS Code. It talks to the server and hands the tool list to the LLM.
- **MCP server**: `golang/mcp`. It exposes the tools and does the actual work when one is called.

A complete interaction:

```mermaid
sequenceDiagram
    autonumber
    participant LLM
    participant Client as MCP client<br/>(Claude Code)
    participant MCP as MCP server<br/>(golang/mcp)
    participant Rails

    Client->>MCP: POST /mcp initialize (no token)
    MCP-->>Client: 401 + WWW-Authenticate resource_metadata
    Note over Client,Rails: OAuth discovery, registration, browser consent, token — all with Rails
    Client->>MCP: POST /mcp initialize + Bearer token
    MCP->>Rails: POST /api/v1/internal/oauth/introspect
    Rails-->>MCP: active, aud, scope
    MCP-->>Client: capabilities + Mcp-Session-Id
    Client->>MCP: POST /mcp tools/list
    MCP-->>Client: [{name: "read_file", description, inputSchema}, ...]
    Client->>LLM: tool list in context + user question
    LLM-->>Client: call read_file(arguments)
    Client->>MCP: POST /mcp tools/call {name, arguments}
    MCP->>Rails: POST /api/v1/internal/oauth/exchange (once per ~5 min, cached)
    Rails-->>MCP: short-lived API token
    MCP->>Rails: GET /api/v2/... + Bearer API token
    Rails-->>MCP: JSON
    MCP-->>Client: {content: [{type: "text", ...}]}
    Client->>LLM: tool result
    Note over LLM: keeps reasoning or answers the user
```

The server can also send messages **on its own initiative**. These need a connection that stays open: the `GET /mcp` SSE stream, or a `tools/call` whose response is itself an SSE stream:

- **progress**: a long-running tool keeps reporting progress.
- **elicitation**: a tool stops midway to ask the user something ("Open the PR against `main`?") and continues after the user answers.
- **sampling**: the server asks the client's LLM to generate some content for it.
- **list_changed / resource change notifications**: the tool list changed, or a subscribed resource was updated.

---

## Decision

Implement the MCP server in Go (`golang/mcp`, Go 1.26+, official SDK `github.com/modelcontextprotocol/go-sdk`), compiled in the `docker/Dockerfile.golang` build environment like the other Go components, but run as **its own container** (see [Why Go §5](#5-independent-operation)). nginx proxies `/mcp` and `/.well-known/oauth-protected-resource/mcp` (the MCP resource metadata, RFC 9728 path form) to it.

The service is an **OAuth resource server only**. Rails stays the authorization server and the owner of all data and permission rules.

**This decision is a bet on future features.** Batches 1 and 2 (read files, query tickets, create PRs) are plain request/response: a `tools/call` arrives, one API call is made, and the result is returned immediately. Rails with the Ruby SDK in stateless mode would handle them fine, with roughly a third of the code and no extra service, nginx routes or introspection cache. Go pays off only if server-initiated features are on the roadmap: confirming before a PR is created (elicitation), running CI with live progress, pushing notifications when tickets change. If they are not, starting on Rails is the cheaper choice. The MCP layer is thin (protocol translation plus service calls), so moving later means rewriting about a thousand lines, and the Ruby SDK's multi-process support may have caught up by then.

---

## Why Go

### What Go actually does

**No data or business logic lives in Go. Every tool ends in a call to `/api/v2`.** Go does only three things:

1. **Protocol translation**: MCP JSON-RPC (`tools/call`) becomes REST calls. This is just as easy in Ruby and has nothing to do with Go.
2. **Token validation**: introspection plus a cache. Also language-independent.
3. **Holding connections for a long time**: this is the real reason for Go.

The key is the difference between two kinds of load:

| | Load on Rails | Duration |
|---|---|---|
| Go calling `/api/v2` | one Puma thread | tens of milliseconds, released when done |
| An agent's open SSE stream | one Puma thread **held**, if served by Rails | the whole session, possibly tens of minutes |
| Elicitation waiting for the user | one Puma thread **held**, if served by Rails | as long as the user takes to decide |

Production Puma has only two threads. If MCP lived in Rails, two agents holding a stream would freeze the Web UI. With Go, all the long waits are carried by goroutines; Rails only ever sees short requests, no different from ordinary API calls.

In one sentence: **Go is a connection-holding layer in front of Rails, so Rails only handles short requests.**

### 1. Streamable HTTP needs long-lived connections; Puma does not suit them

Streamable HTTP keeps HTTP connections open in three cases:

| Stream | Purpose |
|--------|---------|
| `GET /mcp` SSE stream (stateful session) | server → client notifications and requests at any time |
| `subscriptions/listen` stream | resource change subscriptions, with a keepalive frame every 15 s |
| POST answered as an SSE stream | progress notifications while a tool runs |

With the Ruby SDK's Streamable HTTP transport (a plain Rack response, unlike ActionCable's hijacked `/cable` sockets), Puma serves each open stream with one thread for its whole lifetime. Production runs `RAILS_MAX_THREADS=5` per worker with `WEB_CONCURRENCY=4` workers by default (`docker/rails/puma.rb`, sized in `docker/config.example.yml`), so a handful of connected agents holding a GET stream can occupy every thread of a worker and block the Web UI and the API. Raising the thread count only moves the limit: the cost is still one thread per connected agent, shared with Web traffic.

Go serves each connection with a goroutine. Thousands of idle SSE streams are cheap, and they are isolated from Web traffic.

This isolation covers held connections only. Every tool call still ends in a short `/api/v2` request, so concurrent tool-call throughput remains bounded by Puma threads shared with Web traffic.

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

- `golang/auth` already provides the HMAC request signing used by every Go component to call `/api/v1/internal/*`.
- `golang/common/redis` provides the Redis client used for the introspection cache.
- `docker/Dockerfile.golang` is the shared Go build environment (on `gitskiff/go-base`, `docker/Dockerfile.go-base`) (source mounted, `go build` run manually, static binaries); MCP is one more binary built there.

### 5. Independent operation

The existing Go components (gitaly, git-gate) run inside the `rails` container, started by `docker/rails/entrypoint.sh` (`START_GITALY`, `START_GITGATE`). MCP deliberately does **not** follow that pattern: it gets its own compose service, otherwise the points below do not hold.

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
| Deployment | extra binary, own compose service, nginx routes | one route |
| Tests | Go unit tests with a fake Rails, plus integration runs | existing integration test setup |

Rails is cheaper for batch 1 alone. It was rejected because its ceiling (no long-lived streams) would be hit by the first feature that needs server-initiated messages, and moving later would mean rewriting the server.

---

## Architecture

```mermaid
flowchart LR
    agent["AI agent<br/>Claude Code / Cursor / VS Code"]
    browser["User's browser"]

    subgraph edge["nginx"]
        nginx_mcp["/mcp<br/>/.well-known/oauth-protected-resource/mcp"]
        nginx_rails["all other paths"]
    end

    subgraph mcp["golang/mcp (Go)"]
        mcp_meta["Protected resource metadata"]
        mcp_auth["Bearer middleware<br/>401 + WWW-Authenticate"]
        mcp_tools["Tools<br/>read: repos, files, diffs, tickets, wiki, sprints, KB<br/>write: tickets, comments, PRs, commits, releases, wiki, sprints, KB"]
    end

    subgraph rails["Rails (Puma)"]
        oauth["Authorization server<br/>/.well-known/oauth-authorization-server<br/>/oauth/register, /oauth/authorize, /oauth/token"]
        introspect["/api/v1/internal/oauth/introspect<br/>/api/v1/internal/oauth/exchange<br/>HMAC signed"]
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
    mcp_tools -- "6. exchange MCP token for API token" --> introspect
    mcp_tools -- "7. tool data as the user" --> api

    oauth --> pg
    introspect --> pg
    api --> pg
    api --> gitaly
```

1. The agent calls `/mcp`. Without a valid token it gets `401` pointing at the MCP protected resource metadata, which names Rails as the authorization server.
2. The agent registers itself (RFC 7591), then gets and refreshes tokens from Rails with `resource=<mcp_url>`.
3. The user signs in and approves the agent on the Rails consent page.
4. For each MCP request the Go service looks up the token in the Redis cache.
5. On a cache miss it calls the Rails introspection endpoint (HMAC signed with `golang/auth`) with `resource=<mcp_url>`, so Rails already rejects tokens issued for another audience, and then checks `active`, `aud` and the tool's scope itself.
6. Tools fetch and change data only through `/api/v2`, so Rails applies the user's permissions. Go exchanges the user's MCP token for a short-lived API token (HMAC-signed request) and calls the API with it like any OAuth client; see "Calling the API" below.

Go never connects to PostgreSQL or Gitaly.

### Responsibilities

| Concern | Owner |
|---------|-------|
| Authorization server: metadata, dynamic registration, consent, tokens, `resource` binding | Rails (Doorkeeper) |
| MCP protected resource metadata, `401` + `WWW-Authenticate: Bearer resource_metadata="<url>/.well-known/oauth-protected-resource/mcp"` | Go |
| Token validation: `active`, `aud == mcp_url`, required scope per tool | Go, via Rails introspection (which also checks `resource`) |
| Data, permissions (Pundit + token scope), business rules | Rails — Go never reads the database and never duplicates rules |

### Rules

- **No database access from Go.** All data goes through `/api/v2`; ticket dynamic fields, visibility and roles stay in Rails.
- **Introspection cache**: Redis, TTL ≤ 60 s; a revoked token stays usable for at most one TTL. Inactive results may be cached briefly too, to absorb retries with a bad token. Cache keys are the SHA-256 of the token, never the raw value. Never cache past the token's `exp` (`exp` is `null` for non-expiring tokens). Cache hits skip introspection, so `last_used_at` can lag by up to one TTL.
- **Scopes** use the API vocabulary (`<resource>:<read|write>`, resources from `PersonalAccessToken::RESOURCES`, e.g. `repo:read`, `ticket:write`). Each tool declares the scope it needs and checks it against the introspection `scope` before calling Rails; Rails checks again.
- **Tool errors**: Rails `401` / `403` / `404` / `422` map to MCP tool errors with the Rails message; nothing is retried automatically.
- **No delete tools.**

### Calling the API (token exchange)

MCP tokens are bound to the MCP resource, and `/api/v2` never accepts them, signed or not: v2 is the open API and only takes PATs and API-audience OAuth tokens. For each user token Go first calls `POST /api/v1/internal/oauth/exchange` (RFC 8693, HMAC signed with `golang/auth`) with `{ subject_token }`; Rails checks the MCP token (active, MCP audience, active user, user application) and issues an API-audience token for the same user, application and scopes, valid for 5 minutes or the subject's remaining lifetime, whichever is shorter, without a refresh token. Go then calls `/api/v2` with `Authorization: Bearer <API token>` and no signature, exactly like any OAuth client, so scopes and permissions are enforced unchanged.

- **Cache**: `gitskiff.Client` keeps exchanged tokens in memory, keyed by the SHA-256 of the MCP token, and renews them 30 s before expiry; one exchange per agent token every few minutes. Raw tokens never reach Redis or logs. A `401` from the API drops the cached token (e.g. the user revoked the application), so the next call exchanges afresh — and fails with a reconnect message if the grant is gone.
- **Why not forward the MCP token on a signed request** (the earlier design): API v2's authentication then depended on the internal shared secret, and the public API carried a special case for one internal caller. With the exchange, the signature is only used between services, and v2 has a single rule.
- **Why not plain HMAC with the MCP service asserting the user**: it would make the MCP service — and anyone holding the shared `internal_token` — able to act as any user with any scope, and it would need a second copy of every v2 endpoint. The user's own grant must keep bounding what an agent can do.
- **Exposure**: a leaked MCP token is useless against the API without the internal secret; a leaked exchanged token is an ordinary API token that expires within 5 minutes.
- Go only puts RFC 3986 unreserved characters into path segments (`gitskiff.ValidSegment`); free-form values (file paths, refs, search text) go into the query.

### Rails side (done)

- `POST /api/v1/internal/oauth/introspect` — `Api::V1::Internal::OauthController`, see [api_design.md](api_design.md#internal-endpoints). Accepts `token` and an optional `resource` (when given, the token must have been issued for it). Returns `active`, `token_type`, `sub`, `user_id`, `username`, `scope`, `client_id`, `aud`, `iat`, `exp` (`null` when the token does not expire), and touches `last_used_at`. Unknown, expired or revoked tokens, inactive users and non-user applications all yield `{ "active": false }` with `200`.
- `gitskiff.oauth.mcp_url` (`GITSKIFF_MCP_URL`, default `<url>/mcp`) is accepted as an RFC 8707 `resource`.
- `POST /api/v1/internal/oauth/exchange` — same controller: exchanges an MCP-audience `subject_token` for a 5-minute API token (`400 invalid_grant` otherwise); covered by `test/integration/api/v1/internal/oauth_test.rb`.
- `/api/v2` rejects MCP-audience tokens (`Api::BaseController#oauth_token_user` accepts `for_api?` tokens only, no internal signature); covered by `test/integration/api/v2/mcp_tokens_test.rb`.
- Rails serves its own API resource metadata at `/.well-known/oauth-protected-resource/api/v2`. The nginx location for MCP metadata must therefore be an exact match on `/.well-known/oauth-protected-resource/mcp`, never a prefix match on `/.well-known/oauth-protected-resource`.

---

### Go side (done)

`golang/mcp` (module `gitskiff.dev/mcp`, binary `gitskiff-mcp`); see its [README](../golang/mcp/README.md) for configuration and [CLAUDE.md](../golang/mcp/CLAUDE.md) for conventions. In development it runs from `Procfile.dev` on port 3005 behind the dev nginx, as the mcp image (`bin/dev-go build mcp`).

Tools and their scopes (each tool maps to one `/api/v2` endpoint and needs that endpoint's `requires_scope`):

| Scope | Tools |
|-------|-------|
| `user:read` | `get_me`, `list_namespaces`, `get_namespace`, `list_my_events` |
| `repo:read` | `list_repos`, `get_repo`, `get_tree`, `get_file_contents`, `search_files`, `list_branches`, `list_tags`, `list_commits`, `get_commit`, `compare_refs`, `get_tree_commits`, `list_ref_names`, `get_branch`, `get_tag`, `list_repo_members`, `list_releases`, `get_release` |
| `repo:write` | `create_repo`, `create_branch`, `rename_branch`, `create_tag`, `update_tag`, `create_commit`, `create_release`, `update_release` |
| `pull_request:read` | `list_my_pull_requests`, `list_pull_requests`, `get_pull_request`, `get_pull_request_files`, `list_pull_request_commits`, `list_pull_request_comments`, `list_pull_request_reviews` |
| `pull_request:write` | `create_pull_request`, `comment_on_pull_request`, `review_pull_request`, `update_pull_request`, `edit_pull_request_comment` |
| `ticket:read` | `list_my_tickets`, `list_team_tickets`, `get_team_ticket`, `list_ticket_types`, `list_ticket_states`, `list_ticket_priorities`, `list_ticket_children`, `list_team_labels`, `list_repo_issues`, `get_repo_issue`, `list_issue_comments` |
| `ticket:write` | `create_team_ticket`, `update_team_ticket`, `create_repo_issue`, `comment_on_issue`, `update_repo_issue`, `edit_issue_comment` |
| `wiki:read` | `list_wiki_pages`, `get_wiki_page`, `search_wiki`, `list_wiki_page_history`, `get_wiki_page_version` |
| `wiki:write` | `create_wiki_page`, `update_wiki_page` |
| `team:read` | `list_sprints`, `get_sprint`, `list_kb_entries`, `search_kb`, `get_kb_doc` (sprints and knowledge bases share the `team` scope, as in the API) |
| `team:write` | `create_sprint`, `update_sprint`, `create_kb_folder`, `update_kb_folder`, `create_kb_doc`, `update_kb_doc` |

Comments need nothing beyond `ticket:write` / `pull_request:write`. Team tickets have no comment endpoint in the API yet, so there is no tool for them.

`create_commit` is the one POST tool annotated `destructiveHint: true`: its `delete` / `move` actions remove files from the branch head (the history keeps them, so it is still not a delete tool). Clients that request scopes from `scopes_supported` (Claude Code) now also ask for `repo:write`, `wiki:read`, `wiki:write` and `team:write`; existing connections must sign in again to get them.

---

## Open items

1. **Session storage across Go replicas.** One replica keeps sessions in memory. Several replicas need sticky routing in nginx (by `Mcp-Session-Id`) or a shared store; decide when scaling beyond one.
2. **Production deployment** (dev wiring is done): build the binary in the `Dockerfile.golang` environment, add a dedicated `docker/compose.yml` service (not started from the Rails `entrypoint.sh`), nginx locations for `/mcp` (no buffering, long read timeout) and `= /.well-known/oauth-protected-resource/mcp`, configuration (Rails base URL, internal token, Redis, MCP public URL).
3. **Client compatibility checks**: Claude Code, Cursor and VS Code against the deployed service (discovery, registration, consent, tool calls, refresh).
