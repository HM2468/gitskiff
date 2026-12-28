# Webhooks (Payload v1)

> The user-facing rules of this document are also the user manual's `webhooks` page (`/manual/<page>`, text in `config/locales/manuals.*.yml`). A rule change updates both.

A webhook sends an HTTP `POST` with a JSON body to a configured URL whenever a subscribed event happens. Hooks are configured in **Repo → Settings → Web Hooks** (URL, authentication, custom headers, events, active). This document is the public contract of the request; internals of the pipeline are in [event_bus_design.md](../design/event_bus_design.md).

CI pipeline triggers use a separate contract (`check_run.requested`), configured
through team integrations and repository jobs. Per-run callbacks use
`POST /api/v1/hooks/cicd/runs/:id`. See [CI/CD contracts](../design/cicd_design.md);
the rules below describe repository event webhooks.

## Request

```
POST <hook url>
Content-Type: application/json
X-Gitskiff-Event: pull_request.merged
X-Gitskiff-Delivery: 4812
X-Gitskiff-Timestamp: 1790000000
X-Gitskiff-Webhook-Version: 1
<auth header, if configured>
<custom headers, if configured>
```

| Header | Value |
|--------|-------|
| `X-Gitskiff-Event` | Event key, same as `event` in the body |
| `X-Gitskiff-Delivery` | Delivery id, same as `delivery_id`. A redelivery gets a **new** id |
| `X-Gitskiff-Timestamp` | Unix seconds when this attempt was sent (changes on every retry) |
| `X-Gitskiff-Webhook-Version` | `1` |

These names (and `Content-Type`, `Host`, ...) are reserved: auth and custom headers cannot use them (`WebHook::RESERVED_HEADERS`).

A delivery succeeds on any `2xx` response. The request times out after 10 seconds. URLs resolving to localhost or private networks are refused.

## Body

```json
{
  "event": "ticket.state_changed",
  "action": "state_changed",
  "event_id": 1203,
  "delivery_id": 4812,
  "occurred_at": "2026-09-30T02:15:00Z",
  "test": false,
  "sender": { "id": 7, "username": "ann", "name": "Ann", "avatar_url": "https://...", "url": "https://.../profile/ann" },
  "team": { "id": 2, "name": "Acme", "path": "acme", "url": "https://.../acme" },
  "repository": { "id": 3, "name": "App", "path": "app", "full_path": "acme/app", "full_name": "Acme / App",
                  "private": true, "default_branch": "main", "description": null, "url": "https://.../acme/app" },
  "object_type": "ticket",
  "object": { "...": "see below" },
  "changes": { "state": { "from": { "id": 1, "name": "Open" }, "to": { "id": 2, "name": "Done" } } },
  "details": {}
}
```

| Field | Type | Notes |
|-------|------|-------|
| `event` | string | `<category>.<action>`, see [Events](#events) |
| `action` | string | Part of `event` after the first dot |
| `event_id` | integer | Stable across retries and redeliveries — use it to de-duplicate |
| `delivery_id` | integer | Unique per delivery |
| `occurred_at` | string | ISO 8601, UTC |
| `test` | boolean | `true` for deliveries sent with the **Test** button |
| `sender` | User \| null | Who triggered the event; `null` for system actions |
| `team` | Team \| null | |
| `repository` | Repository \| null | `null` for team-level objects (sprints) and tickets without a repo |
| `object_type` | string \| null | `ticket`, `pull_request`, `comment`, `push`, `release`, `sprint` |
| `object` | object \| null | Shape depends on `object_type`; `null` when the object no longer exists or a test had no sample |
| `changes` | object | What changed, `{ field: { from, to } }`; `{}` when not tracked for the event |
| `details` | object | Event-specific extras, see [Events](#events); `{}` otherwise |

Every key listed in this document is always present; missing values are `null`. New keys may be added within v1 — ignore unknown keys. Removing or renaming a key requires a new version.

**Privacy**: account emails are never sent. The only emails in a body are git commit author emails in `push` objects (they are part of the commit).

### Shared shapes

| Shape | Fields |
|-------|--------|
| User | `id`, `username`, `name`, `avatar_url`, `url` |
| Team | `id`, `name`, `path`, `url` |
| Repository | `id`, `name`, `path`, `full_path` (`namespace/repo`), `full_name`, `private`, `default_branch`, `description`, `url` |
| Label | `id`, `name`, `color` |
| Commit | `id` (sha), `message`, `timestamp`, `url`, `author` `{name, email}` |

### Objects

| `object_type` | Fields |
|---------------|--------|
| `ticket` | `id`, `ident` (the ticket type's key and the ticket's number, e.g. `ISSUE-12`), `title`, `body` (Markdown), `state` (phase: `not_started`, `progressing`, `resolved` or `rejected`), `state_name`, `type_name`, `url`, `created_at`, `updated_at`, `author` (User), `assignee` (User \| null), `collaborators` (User[]), `labels` (Label[]) |
| `pull_request` | `id`, `iid`, `title`, `body`, `state`, `source_branch`, `target_branch`, `merged`, `merge_status`, `merge_commit_sha`, `url`, `created_at`, `updated_at`, `closed_at`, `author` (User), `reviewers` (User[]), `labels` (Label[]) |
| `comment` | `id`, `body`, `commit_id`, `url`, `created_at`, `updated_at`, `author` (User), `target` `{type, id, iid, ident, title, type_name}` (`type`: `Ticket` / `PullRequest` / `Commit`) |
| `push` | `ref`, `before`, `after`, `created`, `deleted`, `total_count`, `commits` (Commit[], at most 12, newest first), `head_commit` (Commit \| null) |
| `release` | `id`, `tag`, `title`, `body`, `url`, `created_at` |
| `sprint` | `id`, `title`, `status`, `start_date`, `end_date`, `started_at`, `completed_at`, `url` |

Display names (`state_name`, `type_name`, `changes.*.name`) are resolved when the event is recorded and may be in any configured locale — use the `id`s for logic.

## Events

Push/tag delivery also follows the [bulk push rules](../git/bulk_push_rules.md):
by default, a successful push changing 10 or more user branch/tag refs
suppresses the corresponding push webhooks instead of delaying them.
CI remains independent. See [Git hook business logic](../git/git_hooks.md) for
the push lifecycle and the shared `limits.bulk_push_refs_threshold` setting.

Repo webhooks can subscribe to:

| Event | `object_type` | `changes` / `details` |
|-------|---------------|-----------------------|
| `pull_request.created` / `reopened` / `closed` / `merged` | `pull_request` | |
| `pull_request.review_passed` | `pull_request` | |
| `pull_request.push_code` | `pull_request` | |
| `repo.push_code` | `push` | branch pushes; `created` / `deleted` mark branch creation / deletion |
| `repo.push_tag` | `push` | tag pushes |
| `repo.comment` | `comment` | commit comments |
| `repo.release_created` | `release` | |

Team webhooks (team settings → Webhooks, `repo_id` nil) subscribe to the ticket, comment and sprint events below; pull request and repository events are configured per repository. System hooks (`hook_type: system`, no settings UI yet) may subscribe to all of them, including the remaining pull request events:

| Event | `object_type` | `changes` / `details` |
|-------|---------------|-----------------------|
| `ticket.created`, `ticket.deleted` | `ticket` | |
| `ticket.state_changed` | `ticket` | `changes.state` `{from, to}` as `{id, name}` |
| `ticket.type_changed` | `ticket` | `changes.type` `{from, to}` as `{id, name}` |
| `ticket.assigned`, `ticket.unassigned` | `ticket` | `changes.assignee` `{from, to}` as `{id, name}` or `null` |
| `ticket.collaborator_added` / `collaborator_removed` | `ticket` | `details.user_id` |
| `ticket.file_uploaded` / `file_deleted` | `ticket` | `details.file_id`, `details.file_name` |
| `comment.created` | `comment` | |
| `pull_request.reviewer_assigned` / `reviewer_unassigned` | `pull_request` | `details.user_id` |
| `pull_request.ticket_updated`, `label_updated`, `draft_set`, `draft_cancelled` | `pull_request` | |
| `sprint.created` / `started` / `finished` | `sprint` | |

The full list lives in `EventBus::Registry` (`app/services/event_bus/registry.rb`); repo hooks may only pick `user_subscribable` events.

## Authentication

Choose one per hook; custom headers are sent in every mode.

| Mode | Sends |
|------|-------|
| None | nothing |
| Token | `<header name>: <secret>` verbatim, e.g. `Authorization: Bearer abc` |
| HMAC | `<header name>: <value template>` with `{signature}` = HMAC(secret, rendered sign template) |

HMAC options: algorithm `sha1` / `sha256` / `sha512`, encoding `hex` / `base64`, **sign template** (must contain `{body}`) and **value template** (must contain `{signature}`). Templates and custom header values may use `{timestamp}`, `{delivery_id}` and `{event}` — the same values as the `X-Gitskiff-*` headers of that attempt. Defaults are GitHub-compatible: sign `{body}`, value `sha256={signature}`, hex.

Common presets:

| Style | Header | Sign template | Value template |
|-------|--------|---------------|----------------|
| GitHub | `X-Hub-Signature-256` | `{body}` | `sha256={signature}` |
| Stripe | `Stripe-Signature` | `{timestamp}.{body}` | `t={timestamp},v1={signature}` |
| Slack | `X-Slack-Signature` | `v0:{timestamp}:{body}` | `v0={signature}` |

### Replay protection

Signing only `{body}` proves origin but lets a captured request be replayed. Include the timestamp in the signed content (e.g. sign template `{timestamp}.{body}`) and on the receiver:

1. read `X-Gitskiff-Timestamp`, reject if it is more than ~5 minutes from now;
2. recompute the HMAC over `"<timestamp>.<raw body>"` and compare in constant time;
3. optionally remember `event_id` / `X-Gitskiff-Delivery` to drop duplicates.

```ruby
# Receiver example (Rack / Rails), sign template "{timestamp}.{body}", value "sha256={signature}"
ts   = request.headers['X-Gitskiff-Timestamp'].to_i
body = request.raw_post
halt 401 if (Time.now.to_i - ts).abs > 300
expected = 'sha256=' + OpenSSL::HMAC.hexdigest('SHA256', ENV['HOOK_SECRET'], "#{ts}.#{body}")
halt 401 unless ActiveSupport::SecurityUtils.secure_compare(expected, request.headers['X-Signature'].to_s)
```

Always verify against the **raw** request body, not a re-serialized JSON object.

## Retries, history and auto-disable

- A failed attempt (non-`2xx`, timeout, connection error) is retried by Sidekiq up to **5 times** with exponential backoff — 6 attempts in total. Every attempt is logged (status, request headers with auth / custom header values replaced by `[FILTERED]`, response headers and body up to 5,000 characters).
- **Deliveries** page (`Settings → Web Hooks → Deliveries`): newest first, status, attempt count, the v1 body, and per-attempt request / response details. **Redeliver** queues a copy of the delivery with a new `delivery_id` (same `event_id` and payload).
- **Test**: pick one of the hook's events; GitSkiff sends the payload of the latest real event of that type in the repository with `"test": true` (or an empty `object` if there is none yet). The result appears on the Deliveries page.
- **Auto-disable**: after **10** consecutive deliveries that failed all retries (`WebHook::AUTO_DISABLE_THRESHOLD`), the hook is switched off and marked *Auto-disabled*. Any successful delivery resets the counter; re-enabling the hook in its settings resets it too. Deliveries to an inactive hook are skipped.

## Code map

| Area | Files |
|------|-------|
| v1 body | `app/serializers/webhooks/v1/payload.rb` (envelope), `app/serializers/webhooks/v1/entities.rb` (whitelists) |
| Sending | `app/services/dispatcher/channels/webhook.rb`, `app/services/dispatcher/http_delivery.rb`, `app/jobs/dispatcher/delivery_job.rb` |
| Model | `app/models/web_hook.rb` (auth, reserved headers, auto-disable) |
| Test / redeliver | `app/services/event_bus/webhook_test_service.rb`, `app/services/event_bus/webhook_redeliver_service.rb` |
| UI | `Repos::SettingsController#web_hooks` / `web_hook_deliveries` / `test_web_hook` / `redeliver_web_hook`, `app/views/repos/settings/web_hook*.html.erb`, `_web_hook_*` partials |
| Tests | `test/serializers/webhooks/v1/payload_test.rb` |

Changing the body: the internal payload (`app/services/event_bus/serializers/**`) may change freely; the v1 body only changes through `app/serializers/webhooks/v1/`, together with this document and the payload test.
