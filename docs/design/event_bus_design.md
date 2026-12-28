# Event Bus Design

The event bus is GitSkiff's single notification pipeline: business code publishes a named event once, and the bus decides who and what receives it — the in-app inbox, email, repo / team webhooks and team IM integrations (Feishu, Slack, WeCom, DingTalk).

| Stage | Code | Runs in |
|-------|------|---------|
| Publish | `EventBus.publish` → `EventBus::Publisher` | caller's request / job, inside its transaction |
| Fan out | `EventBus::FanoutJob` → `EventBus::Fanout` | Sidekiq `notification` queue, after commit |
| Deliver | `Dispatcher::DeliveryJob` → `Dispatcher::Router` → `Dispatcher::Channels::*` | Sidekiq, one job per delivery |
| Read | `Users::InboxController`, `EventBus::InboxService`, `InboxBroadcaster` | Web + ActionCable |
| Configure | `NotificationSettingsController`, `NotificationUnsubscribesController`, repo / team webhook settings | Web |

## Rules that always apply

All notifications (inbox, email, webhooks, IM) go through `EventBus.publish(key, actor:, subject:, ...)`; never call mailers, hooks or IM clients directly.
- Every event key is declared in `EventBus::Registry` and has a publish call; add `event_bus.events.<key>` to both locales.
- Message content comes from the Presenter (`app/services/event_bus/presenters/`) — change it there, not in mail / inbox views.
- Recipient reasons are internal to Fanout; never persist or display them.
- Webhook bodies are the public v1 contract: change them only in `app/serializers/webhooks/v1/`, together with [docs/api/webhooks.md](../api/webhooks.md) and its payload test; never send account emails.

## Design decisions

- **One registry, one entry point.** Every event key is declared in `EventBus::Registry`; `EventBus.publish` with an unregistered key raises. Business code never talks to mailers, hooks or IM directly.
- **Persist first, deliver later.** Publishing only writes a `notify_events` row and enqueues a job. The fan-out job is enqueued **after the surrounding transaction commits** (`enqueue_after_transaction_commit`), so a rollback drops both the event and its notifications.
- **One delivery row per recipient × channel (or per target).** Each row has a deterministic `idempotency_key`, so re-running a fan-out never duplicates deliveries, and each row is retried independently.
- **Serialize once, present per channel.** The payload is built once per event (from the live subject, or from a snapshot if the subject was destroyed). Each channel renders it through the same Presenter into `{title, body_md, url}` in the recipient's locale — the inbox, email and IM show the same content.
- **The activity stream is a separate system.** The `events` table (repo activity feed, contributions) is not part of this pipeline. The only bridge is `Event#on_event_commit`, which publishes `repo.push_code` / `repo.push_tag` for push events.
- **Webhooks get a versioned projection, not the internal payload.** `Webhooks::V1::Payload` whitelists the internal payload into the public v1 body at send time, so Presenters / inbox / snapshots can keep evolving without breaking receivers. Webhook auth stays user-configurable (token / HMAC templates) instead of one fixed signature header.
- **Recipient "reason" is internal only.** Recipient resolvers tag each user with a reason (mentioned, assignee, ...), but it is only used inside Fanout to compute the inbox flags; it is not stored (the `notify_deliveries.reason` column was dropped in `20260930000001`) and never shown to users.

---

## Tables

| Table | Model | Role |
|-------|-------|------|
| `notify_events` | `NotifyEvent` | One row per published event — the event log |
| `notify_deliveries` | `NotifyDelivery` | One row per recipient × channel or per hook / route target; doubles as the **inbox** for `channel = 'database'` |
| `notify_logs` | `NotifyLog` | One row per HTTP attempt (webhook + IM) |
| `notify_preferences` | `NotifyPreference` | Per-user opt-out / opt-in overrides of the registry defaults |
| `notify_integrations` | `NotifyIntegration` | Team-level IM bot configuration (provider, credentials) |
| `notify_routes` | `NotifyRoute` | Which events go to which IM integration |
| `web_hooks` | `WebHook` | Repo- and team-level HTTP webhooks |
| `events` | `Event` | Activity stream — **not** part of the bus (see above) |

### `notify_events`

Written by `Publisher`, read by `Fanout`.

| Column | Meaning |
|--------|---------|
| `event_key` | Registry key, e.g. `ticket.assigned` |
| `actor_type` / `actor_id` | Who did it (usually `User`) |
| `subject_type` / `subject_id` | The business object (`Ticket`, `PullRequest`, `Comment`, `TeamMember`, `Release`, `Event`, `Sprint`, ...); `subject_id` is a string |
| `team_id`, `sprint_id` | Context passed by the publisher; `team_id` drives team webhooks and IM routes |
| `repo_id` | Derived by `Publisher#resolve_repo_id` from the subject (`Repo#id` or `subject.repo_id`, `0` → `nil`); drives repo webhooks and inbox repo grouping |
| `metadata` | Free-form event data from the publisher (e.g. old / new state, `collaborator_id`) |
| `snapshot` | Payload serialized at publish time when the subject is already destroyed (e.g. `ticket.deleted`); Fanout prefers it over re-serializing |
| `occurred_at` | Event time |
| `status` | `pending` → `processing` → `completed` / `failed` (set by Fanout) |

### `notify_deliveries`

Written by `Fanout`, updated by `DeliveryJob` / channels, read by the inbox.

| Column | Meaning |
|--------|---------|
| `notify_event_id` | Parent event |
| `channel` | `database email webhook feishu slack wechat_work dingtalk` (`NotifyDelivery::CHANNELS`) |
| `recipient_type` / `recipient_id` | Target user for `database` / `email` |
| `target_type` / `target_id` | `WebHook` for `webhook`, `NotifyRoute` for IM channels |
| `idempotency_key` | Unique: `"<event_id>-<channel>-<user\|webhook\|route>-<id>"` |
| `payload` | The serialized event payload (copied from the event's single serialization) |
| `status` | `pending` / `processing` / `delivered` / `failed` / `skipped` |
| `attempts_count`, `last_error`, `delivered_at` | Delivery bookkeeping (`last_error` also records skip reasons) |
| `repo_id` | Copied from the event; inbox "by repo" grouping |
| `inbox_mention` | Inbox only: recipient was @mentioned (drives the "Mentions" tab) |
| `inbox_direct` | Inbox only: recipient was mentioned / assignee / reviewer (drives "Participating") |
| `inbox_read`, `inbox_muted` | Inbox only: read / mute state of the thread row |

Inbox semantics: `Channels::Database` **merges** deliveries into one thread row per (recipient, subject, mention flag). A new event refreshes the existing row (payload, repo_id, unread, `delivered_at`) and its own row is marked `skipped`; a muted thread makes new rows `skipped`. Deliveries of one thread are serialized by a transaction-scoped advisory lock (`pg_advisory_xact_lock` on the thread key), and a delivery that starts a thread is marked `delivered` inside that lock, so two concurrent events on one subject cannot both create a row. The inbox (`NotifyDelivery.database_inbox`) only reads `delivered` rows. Partial indexes `idx_nd_inbox` / `idx_nd_repo` (`where channel = 'database'`) back the inbox queries.

### `notify_logs`

One row per HTTP attempt, written by `Dispatcher::HttpDelivery`: `http_status`, `request_headers` (auth / custom secret headers stripped), `response_headers`, `response_body`, `error_message`, `status` (`success` / `failed`). Belongs to a delivery.

### `notify_preferences`

| Column | Meaning |
|--------|---------|
| `user_id` | Owner |
| `event_key` | Registry key, or `*` = channel master switch |
| `channel` | `database` / `email` |
| `enabled` | Override value |
| `scope_type` / `scope_id` | `global` (+ `NULL`), `Team` or `Sprint`; only `global` has a UI today |

Only values that **differ from the registry default** are stored — setting a cell back to its default deletes the row; the master switch can only turn a channel off (turning it back on deletes the `*` row). Note: the unique index includes the nullable `scope_id`, so on PG14 it does not constrain global rows; uniqueness relies on the model validation + `find_or_initialize_by`.

### `notify_integrations` / `notify_routes`

- `notify_integrations`: `team_id`, `provider` (`feishu slack wechat_work dingtalk`, `NotifyIntegration::PROVIDERS`), `name`, `config` (e.g. webhook URL), `encrypted_credentials`, `enabled`, `created_by_id`.
- `notify_routes`: `notify_integration_id`, `event_key` (a key or `*`), `enabled`, `config`. Unique per (integration, event_key).
- IM targets ignore registry channels and user preferences: every enabled route of an enabled integration of the event's team matches.

### `web_hooks`

Repo-level (`repo_id` set) or team-level (`repo_id` nil) hooks: `url`, `event_keys` (text[], GIN), `event_filter`, `active`, auth (`auth_type` none / token / HMAC, `auth_header`, `auth_secret`, `auth_config`), `custom_headers`, `hook_type` (`system` / `custom`). Custom hooks may only subscribe to `Registry.subscribable_keys(hook.level)` (`WebHook#event_keys_within_allowed_scope`): repo hooks (`repo_id` set) the `user_subscribable` events, team hooks (`repo_id` nil) the webhook events outside `Registry::REPO_HOOK_CATEGORIES` (ticket, comment, sprint).

---

## Pipeline

```
EventBus.publish(key, actor:, subject:, team:, sprint:, metadata:)          app/services/event_bus.rb
  └─ Publisher        Registry.fetch!(key) → NotifyEvent(pending, repo_id, snapshot if subject destroyed)
                      → EventBus::FanoutJob  (queue notification, retry 3, after commit)
                      → EventBus::Listeners.enqueue: the jobs listed for the key (after commit)
       └─ Fanout      app/services/event_bus/fanout.rb
            ├─ user channels: Recipients::<Resolver>.call → [[user, reason], ...]
            │    × (available_channels ∩ {database, email}) filtered by Preferences::Filter
            ├─ webhook:  if default_channels include webhook → RouteResolver.webhook_targets
            │            (repo hooks for event.repo_id + team hooks for event.team_id)
            ├─ IM:       RouteResolver.integration_targets (NotifyRoute × enabled NotifyIntegration, '*' allowed)
            ├─ payload:  snapshot || serializer, once per event, only if any delivery exists
            └─ NotifyDelivery per target (idempotency_key) → Dispatcher::DeliveryJob (retry 5)
                 └─ Router    channel → Channels::{Database, Email, Webhook, Feishu, Slack, WechatWork, DingTalk}
                              locale: recipient locale / team default / system default
                              Presenter (derived from serializer name) → {title, body_md, url}
                    result:   return → delivered
                              Dispatcher::SkipDelivery → skipped (reason in last_error, no retry)
                              any other error → failed, retried by Sidekiq
                    HTTP channels (webhook + IM) go through Dispatcher::HttpDelivery.post!:
                              synchronous POST, 10s timeout, UrlBlocker check, one notify_logs row
                              per attempt, non-2xx / timeout raises HttpDeliveryError → retry
```

Rows left `pending` by an earlier failed fan-out are re-dispatched when the job retries. Publishing inside a transaction is safe: the job only enqueues after commit.

### Listeners

`EventBus::Listeners::JOBS` (`app/services/event_bus/listeners.rb`) maps event keys to domain jobs that get the `NotifyEvent` id after the publishing transaction commits. They are consumers of the same domain event next to Fanout, not channels: nothing they do reaches inboxes, mail, webhooks or IM, and they never need recipients or presenters. Every listed key must be declared in the Registry (checked by `test/integration/cicd/trigger_test.rb`); each job sets `enqueue_after_transaction_commit = true`. Current listeners: `Cicd::TriggerJob` on `pull_request.created`, `pull_request.reopened`, `pull_request.push_code` and `repo.push_code` (CI/CD triggers, `docs/design/cicd_design.md` 7.1); `Git::MarkRepoChangedJob` on `repo.push_code` and `repo.push_tag` (the repository backup schedule, `RepoBackup#changed_at`, [repository_ha.md](../git/repository_ha.md)). The three pull request events carry `metadata.head_sha`, the commit the event was published for. `metadata.skip_ci` — the push events published for a push receipt carry it, because their CI comes from `Cicd::PushTriggerJob` (one run per push, not one per ref's event) — drops `Cicd::TriggerJob` only; every other listener still gets the event. A bulk push (one summary event, no per-ref events) publishes nothing and marks the backup schedule itself (`Git::PostReceiveJob`).

### Registry

`app/services/event_bus/registry.rb` is the only source of event keys.

```ruby
define 'ticket', subject_class: 'Ticket', serializer: 'TicketSerializer' do
  event 'ticket.assigned', channels: %w[database email webhook], resolver: 'TicketAssigned'
  event 'ticket.collaborator_added', channels: %w[database webhook], optional: %w[email],
        resolver: 'TicketCollaboratorAdded'
  webhook 'ticket.unassigned', 'ticket.deleted'
end

define 'system', subject_class: nil, serializer: 'SystemSerializer', locked: %w[email] do ... end
```

- `channels:` — enabled by default; `optional:` — off by default, users may opt in; `locked:` (per category) — user channels that cannot be switched off.
- `webhook *keys` — webhook-only events (resolver `WebhookOnly`, the category's serializer).
- `user_subscribable: true` — the event may be picked by custom webhooks.
- `preference_key: '<event>'` — notification preferences (and the one-click unsubscribe) of that other event govern this one; the event has no row of its own in the settings matrix (`user_configurable` false). `integrations: false` — no team IM routes, `*` ones included. `security: true` — the email goes to the recipient's security address instead of the notification one (see Email below).
- Per event: `category`, `i18n_key` (`event_bus.events.<key>`), `subject_class`, `resolver`, `serializer`, `default_channels`, `available_channels` (= channels ∪ optional), `locked_channels`, `user_configurable`, `user_subscribable`, `preference_key`, `integrations`.
- Queries: `fetch!` / `fetch`, `preference_key`, `label`, `category_label`, `locked?`, `user_channels_for`, `user_configurable_keys`, `user_subscribable_keys`, `all_webhook_keys`, `grouped_for_ui(kind:)`, `USER_CHANNELS` (`database email`).

### Event catalog (47 events)

D = inbox, E = email, W = webhook; `E?` optional, `E🔒` locked; "−actor" = the actor is excluded.

| Category | Events | Channels | Recipients |
|----------|--------|----------|------------|
| ticket | `created`, `state_changed` | D E W | assignee, author, collaborators, −actor (bulk ops don't publish `state_changed`) |
| | `assigned` | D E W | new assignee, author |
| | `collaborator_added` | D W E? | the new collaborator |
| | `unassigned`, `collaborator_removed`, `type_changed`, `deleted`, `file_uploaded`, `file_deleted` | W | – (`deleted` uses the snapshot) |
| comment | `created` | D E W | mentioned (by username, outside code / links / quotes, only users who can read the target — `Mentions::Parser` / `Mentions::Eligibility`; frozen in `metadata.mentioned_user_ids` at publish and recorded in `comments.mention_notified_user_ids`), target assignee / reviewers / author, parent comment author; users only for PR / ticket comments — commit comments go to W / IM only |
| comment | `mentions_added` | D E | the users an edit newly mentions (`metadata.mentioned_user_ids`: mentioned now, not in `mention_notified_user_ids`), rechecked for read access; actor = the editor. `preference_key: 'comment.created'`, `integrations: false`, no webhook (`repo.comment` still fires on the edit) |
| pull_request | `created` | D E W | reviewers |
| | `reopened`, `closed` | D E W | author |
| | `recheck_requested` | D E? | author |
| | `merged` | D E W | author, reviewers |
| | `review_requested` | D E | requested reviewer (initial reviewers and code owners assigned at creation are covered by `created`) |
| | `review_passed`, `push_code`, `reviewer_assigned`, `reviewer_unassigned`, `ticket_updated`, `label_updated`, `draft_set`, `draft_cancelled` | W | – |
| repo | `release_created` | D W | repo members: team members (team repos) or the owner, plus direct repo members; −actor |
| | `push_code`, `push_tag`, `comment` | W | – |
| sprint | `created`, `started`, `finished` | W | – |
| team | `member_added`, `member_removed`, `member_changed`, `member_role_changed` | D E | the affected member |
| system | `ssh_key_added`, `namespace_path_changed`, `team_created`, `team_destroyed`, `email_binding`, `access_token_created`, `oauth_app_authorized`, `user_password_reset`, `repo_moved`, `repo_backup_verify_failed` | E🔒 | the account (team events: owners; `repo_backup_verify_failed`: the super admins, from the weekly backup restore drill); actor **not** excluded. `email_binding` mails `metadata['email_addresses']` instead of the account address: the new address gets the confirmation link, bound / unbound notices go to that address and the account's security one. `ssh_key_added`, `access_token_created`, `oauth_app_authorized` and `user_password_reset` are `security: true` |

Rules when adding an event: register it in the Registry, add a publish call (inside the business transaction is fine), a resolver in `app/services/event_bus/recipients/` if it has user channels, and `event_bus.events.<key>` in both `app.en.yml` and `app.zh-CN.yml` (`kb_notifications.*.yml` for the knowledge-base events — `config/i18n-tasks.yml` routes each key family to its file). Every registered key must have a publisher and vice versa.

### Recipients

`app/services/event_bus/recipients/*.rb`, one class per resolver, subclassing `Recipients::Base`:

- Implement `collect`, calling `add(users, reason)` in priority order; the first reason per user wins.
- Reasons: `mentioned > assignee > reviewer > author > replied > collaborator`, plus `member`, `owner`, `account`.
- `DIRECT_REASONS` = mentioned / assignee / reviewer → `inbox_direct`; `mentioned` → `inbox_mention`.
- The actor is excluded by default; system resolvers keep them.
- `WebhookOnly` returns nobody.

### Preferences filter

`EventBus::Preferences::Filter.enabled?(user, event, channel)`, in order:

1. channel not in `available_channels` → no;
2. locked channel → yes;
3. `*` master switch for the channel is off → no;
4. event-level preference → use it (a Team / Sprint scoped row beats the global row; master and event rows are fetched in one query);
5. otherwise → whether the channel is a default channel.

### Payload

`app/services/event_bus/serializers/base.rb` builds:

```json
{ "event": "...", "event_id": 1, "occurred_at": "...", "actor": {}, "team": {}, "metadata": {}, "subject": {} }
```

`subject` comes from the category serializer (`TicketSerializer`, `PullRequestSerializer`, `CommentSerializer`, `RepoPushSerializer`, `RepoReleaseSerializer`, `SprintSerializer`, `TeamMemberSerializer`, `SystemSerializer`), composed from entities in `app/services/event_bus/serializers/entities/` (User, Team, Repo, Ticket, PullRequest, Comment, Commit, Label, Sprint). This is an **internal** format (Presenters, inbox, snapshots) and may change; webhooks never send it directly — `Webhooks::V1::Payload` projects it onto the public v1 body ([webhooks.md](../api/webhooks.md)).

`metadata['changes']` (`{field => {from, to}}`) is written by `Ticket#on_ticket_commit` for `state_changed` / `type_changed` / `assigned` / `unassigned` and surfaces as `changes` in the v1 body.

### Presenters

`app/services/event_bus/presenters/*_presenter.rb` turn a payload into `{title, body_md, url}`. The Router derives the presenter from the serializer name (`TicketSerializer` → `TicketPresenter`); `Presenters::Base` provides a generic title ("actor: event name") and body. The Router renders inside `I18n.with_locale` (user channels: the recipient's locale; hooks / IM: the team's `default_locale`; else the system default) and hands channels a `Dispatcher::LocalizedDelivery` whose payload carries the presentation. `Dispatcher::Router.build_presentation(payload)` is also used by the inbox views and mailer previews, so every surface shows the same text — **change the Presenter to change the content everywhere**.

---

## Channels

| Channel | Class | Behavior |
|---------|-------|----------|
| Inbox | `Dispatcher::Channels::Database` | Thread merge / mute (see `notify_deliveries`), then `InboxBroadcaster.changed(user)` |
| Email | `Dispatcher::Channels::Email` → `Dispatcher::Mailer#event_notification` | Skipped when the recipient has no email |
| Webhook | `Dispatcher::Channels::Webhook` | v1 body (`Webhooks::V1::Payload`), `X-Gitskiff-*` headers incl. `X-Gitskiff-Webhook-Version: 1`, token or HMAC auth, custom headers; skipped when the hook is inactive or the URL blocked |
| Feishu / Slack / WeCom / DingTalk | `Dispatcher::Channels::{Feishu, Slack, WechatWork, DingTalk}` < `ImBase` | Provider-specific `build_body`, plain-text title; skipped when route / integration is disabled |

### Email

- `ApplicationMailer` (`app/mailers/application_mailer.rb`): `default_url_options`, `from: Settings.mailer.from`, `SITE_NAME`, helpers. No delivery method — each environment sets it; SMTP settings are injected once by `config/initializers/action_mailer.rb` from `Settings.mailer.smtp`.
- `Dispatcher::Mailer < ApplicationMailer`, layout `notification_mailer` (brand → card → footer with the settings link and, for unsubscribable events, the unsubscribe link).
- Address (`Channels::Email#addresses`): the account's email roles decide it (`Email`, settings → Emails). A `security: true` event goes to `User#security_email_address`, every other event to `User#notification_email_address`; both fall back to the primary address. `system.email_binding` uses its `metadata['email_addresses']`. Devise's password and lock mails follow the security address too (`User#send_devise_notification`).
- Template lookup (`resolve_template`): `events/<category>/<action>` → `events/<category>/default` → `event_notification`; a template only matches when **both** html and text exist. `TEMPLATE_ALIASES` maps legacy `pull_request.assigned` → `review_requested`.
- Per-event templates in `app/views/dispatcher/mailer/events/` only choose the CTA and tone via `render 'card', cta:, tone:`; the body is always the Presenter's `body_md` (`_content` partial, shared with the inbox detail dialog). `system/default` uses `tone: :warning`, no CTA, plus a security notice.
- Unsubscribable events get `List-Unsubscribe` + `List-Unsubscribe-Post: List-Unsubscribe=One-Click`; locked events get neither.
- Threading (`set_thread_headers`): `Message-ID` is `<notification-<delivery_id>@<host>>`, stable across retries. Mails about one subject carry `In-Reply-To` / `References` to the shared root `<ticket-12@<host>>` (`Channels::Email#thread_key`; comments use their target, system events get none). `List-Id` is one list per repo, `<repo.owner.<host>>`, or `<notifications.<host>>` outside a repo.
- Previews: `test/mailers/previews/dispatcher/mailer_preview.rb` (`/rails/mailers/dispatcher/mailer`). Tests: `test/mailers/dispatcher/mailer_test.rb`; real SMTP round-trips: mail integration suite ([testing.md](../testing/testing.md)).

---

## Inbox

- **Routes** (`config/routes/user.rb`, `Users::InboxController`, `UserHomeNamespace` — owner only, others 403):

  | Route | Action |
  |-------|--------|
  | `GET /:username/home` | list; `filter` (all / mentions / participating), `unread=1`, `repo` (id or `none`), `page` |
  | `GET /:username/home/inbox/recent` | bell dropdown, latest `PAGE_SIZE_SM` (lazy Turbo Frame) |
  | `GET /:username/home/inbox/:id` | marks read; frame request → detail dialog, otherwise redirect to the subject (path only, no external host) |
  | `PATCH /:username/home/inbox/mark_read` | `ids`, or every unread row of the current filter |
  | `PATCH /:username/home/inbox/:id/mute` | `muted=true/false`; muting also marks read |

- **Queries**: `EventBus::InboxService` — `list` (unread first, then `delivered_at` desc), `filter_counts`, `repo_counts` (one query), `mark_read!`, `mute!`, `unread_count(user)` (capped at 100 → "99+").
- **Rendering**: `InboxHelper#inbox_presentation` runs `Router.build_presentation` in the viewer's locale; `inbox_title` / `inbox_preview` / the detail dialog use `title` / `body_md`. Rows without a payload (pre-fix data) fall back to `EventBus::InboxEntry` activity sentences.
- **Realtime** (Turbo Streams over ActionCable): `InboxBroadcaster.changed(user)` takes a 1.5s per-user cache lock and schedules `EventBus::InboxBroadcastJob` in 2s, which replaces `#inbox_badge` / `#inbox_recent` on stream `[user, :inbox]` (header, every page) and sends `broadcast_refresh_to [user, :inbox_page]` (morph refresh of the inbox page only).
- **Retention**: `EventBus::InboxCleanupJob`, sidekiq-cron daily 03:30 — deletes read rows > 90 days, unread > 180 days, non-delivered database rows > 90 days (`gitskiff.inbox.read_retention_days` / `unread_retention_days` in `config/settings.yml`). Every other channel is swept by `EventBus::DeliveryCleanupJob`, daily 03:45: email / webhook / IM deliveries and their `notify_logs` older than `gitskiff.notify.delivery_retention_days` (30), then the `notify_events` of that age that no delivery refers to any more.

## Notification settings and unsubscribe

- `GET|PATCH|DELETE /:username/settings/notifications` — `NotificationSettingsController`, backed by `EventBus::Preferences::UserSettings` (`matrix`, `update!`, `reset!`, `unsubscribe!`). Matrix = `Registry.user_configurable_keys` × `USER_CHANNELS`, grouped by category, plus per-channel master switches; locked or unknown cells → 422. Global scope only.
- `GET|POST /-/unsubscribe/:token` — `NotificationUnsubscribesController`, no login; `POST` skips CSRF to accept RFC 8058 one-click. Token: `EventBus::Preferences::UnsubscribeToken` (`message_verifier(:notify_unsubscribe)`, `{user_id, event_key}`, no expiry), generated only for events with an unlocked email channel. Effect: a global `(event_key, email) → false` preference.

## Webhooks

Public contract (body, headers, auth, replay protection, retries): **[webhooks.md](../api/webhooks.md)**.

- Configured in repo settings (`…/settings/web_hooks`, repo `webhook` permission) and team settings (`/:team/settings/web_hooks`, team_setting scope `webhook`, permissions_2 bit 48). Both controllers include `WebHookSettings` (`app/controllers/concerns/web_hook_settings.rb`) and render `app/views/web_hooks/`; the event picker comes from `Registry.grouped_for_ui(kind: :custom, level:)`. Pull request and repo events are left to repo hooks.
- Body: `Webhooks::V1::Payload.build(delivery.payload, delivery_id:)` at send time — the stored delivery payload stays internal, so redeliveries of old rows are also sent as v1. Projections are whitelists in `Webhooks::V1::Entities` (no account email / remark).
- Auth stays configurable (none / token / HMAC templates with `{timestamp}` `{delivery_id}` `{event}`); there is no fixed signature header — replay protection is a sign template such as `{timestamp}.{body}`.
- Retries: `DeliveryJob::RETRIES` (5) → `MAX_ATTEMPTS` 6; `attempts_count` counts failed + successful attempts, one `notify_logs` row each.
- Auto-disable: when a delivery fails its last attempt `WebHook#delivery_failed!` increments `web_hooks.consecutive_failures`; at `AUTO_DISABLE_THRESHOLD` (10) the hook gets `active: false` + `disabled_at`. `delivery_succeeded!` resets the counter; saving the hook with `active: true` clears both.
- Deliveries page (`GET …/settings/web_hooks/:id/deliveries`, `PAGE_SIZE_LG`): status, attempts, rendered v1 body, per-attempt logs; kept for `gitskiff.notify.delivery_retention_days` (see Inbox → Retention). Redeliver (`POST …/deliveries/:delivery_id/redeliver`, `EventBus::WebhookRedeliverService`) copies the payload into a new delivery row (`redeliver-<id>-<hex>` key).
- Test (`POST …/web_hooks/:id/test`, `event_key` param, `EventBus::WebhookTestService`): creates a `NotifyEvent` with `metadata.test = true` and reuses the payload of the latest real event with that key in the hook's repo (team for team hooks), else the serializer output with no subject.

---

## Code map

| Area | Files |
|------|-------|
| Entry + registry | `app/services/event_bus.rb`, `app/services/event_bus/registry.rb` |
| Publish / fan-out | `app/services/event_bus/publisher.rb`, `app/services/event_bus/fanout.rb`, `app/services/event_bus/route_resolver.rb`, `app/jobs/event_bus/fanout_job.rb`, `app/services/event_bus/listeners.rb` |
| Recipients | `app/services/event_bus/recipients/base.rb` + one file per resolver |
| Preferences | `app/services/event_bus/preferences/{filter,user_settings,unsubscribe_token}.rb` |
| Payload | `app/services/event_bus/serializers/*_serializer.rb`, `app/services/event_bus/serializers/entities/*` |
| Presentation | `app/services/event_bus/presenters/*`, `app/services/event_bus/inbox_entry.rb` (legacy fallback) |
| Dispatch | `app/services/dispatcher.rb` (`SkipDelivery`, `HttpDeliveryError`), `app/services/dispatcher/router.rb`, `app/services/dispatcher/localized_delivery.rb`, `app/services/dispatcher/http_delivery.rb`, `app/services/dispatcher/hmac_signer.rb` (shared with CI/CD triggers), `app/jobs/dispatcher/delivery_job.rb` |
| Channels | `app/services/dispatcher/channels/{database,email,webhook,im_base,feishu,slack,wechat_work,ding_talk}.rb` |
| Email | `app/mailers/application_mailer.rb`, `app/mailers/dispatcher/mailer.rb`, `app/views/layouts/notification_mailer.*`, `app/views/dispatcher/mailer/**`, `config/initializers/action_mailer.rb` |
| Inbox | `app/controllers/users/inbox_controller.rb`, `app/helpers/inbox_helper.rb`, `app/services/event_bus/{inbox_service,inbox_broadcaster}.rb`, `app/jobs/event_bus/{inbox_broadcast_job,inbox_cleanup_job}.rb`, `app/views/users/inbox/` |
| Retention | `app/jobs/event_bus/{inbox_cleanup_job,delivery_cleanup_job}.rb` |
| Settings | `app/controllers/users/notification_settings_controller.rb`, `app/controllers/notification_unsubscribes_controller.rb` |
| Webhooks | `app/models/web_hook.rb`, `app/serializers/webhooks/v1/{payload,entities}.rb`, `app/services/event_bus/{webhook_test_service,webhook_redeliver_service}.rb`, `app/controllers/concerns/web_hook_settings.rb`, `app/controllers/teams/web_hooks_controller.rb`, `app/views/web_hooks/`, `test/serializers/webhooks/v1/payload_test.rb` |
| Models | `app/models/notify_{event,delivery,log,preference,integration,route}.rb` |
| Activity bridge | `Event#on_event_commit` (`app/models/event.rb`) |
| Config | `config/settings.yml` (`gitskiff.inbox.*`, `gitskiff.notify.*`, `mailer.*`), `config/sidekiq_cron.yml`, `config/cable.yml` |
| i18n | `event_bus.events.*`, `event_bus.categories.*`, `event_bus.presentation.*`, `event_bus.email.*` |

---

## Known limitations

- **IM integrations have no settings page yet.** The Feishu / Slack / WeCom / DingTalk channels, `notify_integrations` and `notify_routes` exist, but nothing creates them. Planned, in this order: secrets stored with `encrypts` and URLs checked with `UrlBlocker` on save (already checked on send); a team "Integrations" page (new team_setting permission bit `integration`, permissions_2 bit 49) with provider, name, webhook URL, signing secret, enabled, event picker writing `notify_routes` (`*` allowed) and "send test message"; request signing (Feishu HMAC-SHA256 `sign` in the body, DingTalk `timestamp` + `sign` in the query); rich formats from the Presenter output for Slack (Block Kit) and Feishu (interactive card), plain text elsewhere.
- **Mail subjects differ per event**, so clients that thread by subject as well as `References` (Gmail) may not group a subject's mails; header-based clients (Apple Mail, Outlook, Thunderbird) do.
- **Preferences are global only** in the UI; `Preferences::Filter` already honours Team / Sprint scoped rows.
- **The inbox badge is not recalibrated after an ActionCable reconnect**; it catches up on the next change or page load.

## Possible extensions

- `changes` for pull request events (label / ticket updates) in the webhook body — currently `{}`.
- Event description texts (i18n) in the notification settings matrix.
- Due-date reminders: re-introduce `ticket.overdue` with a cron job.
