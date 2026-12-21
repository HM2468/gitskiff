# gitskiff-mcp

The Gitskiff [MCP](https://modelcontextprotocol.io) server. AI agents
(Claude Code, Cursor, ...) connect to it over Streamable HTTP, sign in with
OAuth, and call tools that read and write repositories, pull requests,
tickets and knowledge bases on the user's behalf.

It is an OAuth **resource server** only. Rails issues the tokens, and every
tool call ends up as a Rails `/api/v2` request, so permissions are enforced
in one place. The design and its rationale are in
[docs/mcp_server.md](../../docs/mcp_server.md).

```
agent ──POST /mcp, Bearer gso_...──▶ nginx ──▶ gitskiff-mcp ──/api/v2, Bearer <exchanged API token>──▶ Rails
                                                   │
                                                   ├─ introspect token (cached) ─▶ Rails /api/v1/internal/oauth/introspect
                                                   └─ exchange token (cached)   ─▶ Rails /api/v1/internal/oauth/exchange
```

## Build and run

Requires Go 1.26.11 (the `go` directive of `go.mod`, the minimum of every
`golang/` module).

```bash
make build                                    # -> _build/bin/gitskiff-mcp
make test                                     # Go unit tests
make lint                                     # golangci-lint v2 (installed into _build/tools)
cp config/mcp.yml.example config/mcp.yml      # edit, then:
_build/bin/gitskiff-mcp -c config/mcp.yml
_build/bin/gitskiff-mcp -v                    # version info
```

In development `bin/dev` runs it on port 3005 (Procfile.dev `mcp`) from the
`gitskiff/mcp:dev` image (`docker/Dockerfile.golang`, built by
`bin/dev-go build mcp`; see
[docs/development.md](../../docs/development.md#5-go-services)); the image
entrypoint renders `config/mcp.yml` from `docker/mcp/mcp.yml.tmpl` with the
values `bin/dev-go` passes on every start, so a Go change needs
`bin/dev-go build mcp` and a restart of `bin/dev`. nginx forwards `/mcp`
and `/.well-known/oauth-protected-resource/mcp` to it. A deployment runs
the same image as the `mcp` service of `docker/compose.yml`
([docs/deployment.md](../../docs/deployment.md)). `bin/test` builds the
binary natively (`golang/build-all.sh mcp`) but the test stack does not
start it: the Rails-side tests below run in process.

The default development endpoint is `http://gitskiff.test/mcp`.
Claude Code requires an HTTPS token endpoint for this hostname. For Claude
MCP testing, first opt in to
[Local HTTPS](../../docs/development.md#local-https), then connect:

```bash
claude mcp add -s user --transport http gitskiff https://gitskiff.test/mcp
NODE_EXTRA_CA_CERTS="$(mkcert -CAROOT)/rootCA.pem" claude   # trust the dev certificate
```

This optional setup uses `GITSKIFF_PROTOCOL=https` and a trusted mkcert
certificate; ordinary local development uses HTTP without a certificate.

The agent discovers the authorization server from the 401 challenge,
registers itself (dynamic client registration) and opens the consent page.

The Go unit tests (`make test`) cover the server end to end against a fake
Rails. On the Rails side the MCP-facing OAuth surface — discovery from the
401 challenge, dynamic client registration, the code + PKCE exchange, the
token exchange and its audience rules — is covered in process by
`test/integration/oauth_discovery_test.rb`,
`test/integration/oauth_authorization_flow_test.rb`,
`test/integration/api/v1/internal/oauth_test.rb` and
`test/integration/api/v2/mcp_tokens_test.rb` (`bin/test`); there is no
JSON-RPC tool-call suite, since every tool call is an API v2 request the
api suite already covers. See
[docs/testing.md](../../docs/testing.md#mcp-server-integration-tests).

## Endpoints

| Path | What |
|------|------|
| `/mcp` (path of `app.public_url`) | MCP Streamable HTTP endpoint: POST, GET (SSE), DELETE. Bearer token required |
| `/.well-known/oauth-protected-resource/mcp` | RFC 9728 protected resource metadata, public |
| `/healthz` | Liveness probe, public |

## Configuration

`config/mcp.yml.example` documents every key. The ones that must match
Rails:

| Key | Must equal |
|-----|------------|
| `app.public_url` | `gitskiff.oauth.mcp_url` (default `<gitskiff url>/mcp`). Tokens are bound to it |
| `app.authorization_server` | the Gitskiff base URL (OAuth issuer) |
| `app.internal_token` | `GITSKIFF_INTERNAL_TOKEN` |

`cache.mode: ""` disables the Redis introspection cache; `normal`,
`sentinel` and `cluster` follow `gitskiff.dev/common/redis`.

## Authentication

1. `auth.RequireBearerToken` (go-sdk) takes the bearer token and calls the
   verifier. Missing or invalid tokens get a 401 whose `WWW-Authenticate`
   points at the resource metadata.
2. The verifier introspects the token: `POST /api/v1/internal/oauth/introspect
   {token, resource}`, HMAC-signed with `gitskiff.dev/internalauth`. It
   accepts only active tokens whose `aud` is `app.public_url`.
3. Results are cached in Redis under `mcp:introspect:<sha256(token)>` for
   `introspection.cache_ttl` seconds, never past the token's `exp`. A
   revoked token keeps working for at most that long. Redis errors fall back
   to introspecting every request.
4. Tools never send the MCP token to `/api/v2`, which refuses it. The client
   exchanges it for a short-lived API token (`POST
   /api/v1/internal/oauth/exchange {subject_token}`, HMAC-signed, RFC 8693),
   keeps that in memory per MCP token until 30 s before it expires, and calls
   `/api/v2` with it like any OAuth client. A leaked MCP token cannot be used
   against the API without the internal secret.

## Tools

Defined in `internal/tools/catalog.go`. Each tool maps to exactly one API
endpoint and needs that endpoint's scope; write scopes imply read.

| Area | Tools | Scope |
|------|-------|-------|
| User | `get_me`, `list_namespaces`, `get_namespace`, `list_my_events` | `user:read` |
| | `list_my_tickets` | `ticket:read` |
| | `list_my_pull_requests` | `pull_request:read` |
| Repositories | `list_repos`, `get_repo`, `get_tree`, `get_file_contents`, `search_files`, `list_branches`, `list_tags`, `list_commits`, `get_commit`, `compare_refs`, `get_tree_commits`, `list_ref_names`, `get_branch`, `get_tag`, `list_repo_members`, `list_releases`, `get_release` | `repo:read` |
| | `create_repo`, `create_branch`, `rename_branch`, `create_tag`, `update_tag`, `create_commit`, `create_release`, `update_release` | `repo:write` |
| Pull requests | `list_pull_requests`, `get_pull_request`, `get_pull_request_files`, `list_pull_request_commits`, `list_pull_request_comments`, `list_pull_request_reviews` | `pull_request:read` |
| | `create_pull_request`, `comment_on_pull_request`, `review_pull_request`, `update_pull_request`, `edit_pull_request_comment` | `pull_request:write` |
| Team tickets | `list_team_tickets`, `get_team_ticket`, `list_ticket_types`, `list_ticket_states`, `list_ticket_priorities`, `list_ticket_children`, `list_team_labels` | `ticket:read` |
| | `create_team_ticket`, `update_team_ticket` | `ticket:write` |
| Repository issues | `list_repo_issues`, `get_repo_issue`, `list_issue_comments` | `ticket:read` |
| | `create_repo_issue`, `comment_on_issue`, `update_repo_issue`, `edit_issue_comment` | `ticket:write` |
| Wiki | `list_wiki_pages`, `get_wiki_page`, `search_wiki`, `list_wiki_page_history`, `get_wiki_page_version` | `wiki:read` |
| | `create_wiki_page`, `update_wiki_page` | `wiki:write` |
| Sprints | `list_sprints`, `get_sprint` | `team:read` |
| | `create_sprint`, `update_sprint` | `team:write` |
| Knowledge base | `list_kb_entries`, `search_kb`, `get_kb_doc` | `team:read` |
| | `create_kb_folder`, `update_kb_folder`, `create_kb_doc`, `update_kb_doc` | `team:write` |

There are no delete tools on purpose. `create_commit` is annotated destructive:
its `delete` / `move` actions remove files from the branch head.

Results are the API's JSON. Paginated lists come back as
`{"items": [...], "pagination": {"page", "total_count", "total_pages", "has_next"}}`.
Results larger than `app.max_result_bytes` are truncated with a note.
API errors become tool errors (`isError: true`) carrying the API's status,
code and message, so the model can correct itself.

## Layout

```
cmd/gitskiff-mcp/   main: flags, config, logger, wiring, graceful shutdown
internal/config/    YAML config, defaults, validation
internal/oauth/     token verifier: signed introspection + Redis cache
internal/gitskiff/  /api/v2 client: token exchange + cache, errors, pagination
internal/tools/     tool catalog and the input -> request mapping
internal/server/    http.Handler: MCP endpoint, bearer middleware, metadata, /healthz
config/             mcp.yml.example (the reference), mcp.dev.yml.tmpl (a natively built server run by hand;
                    the image renders docker/mcp/mcp.yml.tmpl instead)
```
