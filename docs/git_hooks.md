# Git hooks: business rules and processing lifecycle

This is the entry point for Gitskiff's server-side Git hook behavior. It
describes the implemented path for SSH/HTTP pushes and web writes through
Gitaly's `UpdaterWithHooks`. Repository event webhooks are a separate,
asynchronous output; their public contract is in [webhooks.md](webhooks.md).

## Responsibilities

| Component | Responsibility |
| --- | --- |
| HTTP / SSH gate | Authenticate the client, authorize repository access through Rails, stream Git traffic to Gitaly. |
| Gitaly / gitaly-hooks | Run Git and the hook lifecycle, carry complete changes and quarantine context, assign a push identity and call Rails internal APIs. |
| Rails `/allowed` | Validate the actor, branch protection and incoming objects before refs change; prepare the pre-write baseline. |
| Custom Go pre-receive | Retain the additional Rails authorization call and client welcome/trace output. |
| Custom Go update | Apply per-branch read-only path policy, using libgit2 file-level diffs. |
| Rails `/post_receive` | Persist the actual successful changes and enqueue one standard ActiveJob for the push. |
| Rails jobs | Apply bulk decisions, process ref effects, dispatch durable child tasks and recover failed queue delivery. |

The custom Go post-receive executable only drains stdin for compatibility
with installed hook symlinks. It does not construct Sidekiq messages, write
Redis or truncate input. The old `branch_limit` is not a product limit.

## One push, from authorization to background work

```mermaid
sequenceDiagram
    participant Caller as Git client / Web write
    participant Gitaly
    participant Rails
    participant DB as PostgreSQL
    participant Worker as ActiveJob / Sidekiq
    Caller->>Gitaly: Git operation (via gate or Rails RPC)
    Gitaly->>Rails: /allowed: proposed changes + quarantine + push_id
    Rails->>Gitaly: Query incoming objects and pre-write refs
    Rails->>DB: If validation passes: prepare receipt with baseline OIDs
    Rails-->>Gitaly: Allow or reject
    Note over Gitaly,Rails: Continue below only for an allowed operation
    Note over Gitaly,Rails: Custom pre-receive authorization, then /pre_receive acknowledgment
    Gitaly->>Rails: Custom update hook requests read-only policy per ref
    Note over Gitaly: Apply successful ref updates
    Gitaly->>Rails: /post_receive: complete successful changes + same push_id
    Rails->>DB: Persist changes, actor and threshold snapshot
    Rails->>Worker: PostReceiveJob.perform_later(receipt.id)
    Rails-->>Gitaly: Acknowledge or report ingestion/enqueue failure
    Worker->>DB: Per-ref effects + checkpoint + durable child tasks
    Worker->>Worker: Execute child tasks; recover unfinished work
```

The calls before the ref write can reject a change. `/post_receive` happens
after Git has changed refs: an error there reports failed post-processing,
**not a rollback of Git data**. Its changes are the successful subset, which
may differ from the proposed changes when individual refs are rejected.

Internal API requests are signed with the shared internal secret; public
client credentials are handled at the gate. `/pre_receive` currently only
acknowledges the counter protocol: Gitskiff has no in-flight reference-counter
consumer. See [architecture.md](architecture.md) for authentication details.

## Ref and push identity contract

- Each change has `<old_oid> <new_oid> <refname>`. The integrated stack accepts
  40-character lowercase SHA-1 OIDs; all-zero old/new values mean creation
  and deletion respectively. SHA-256 pushes are not implemented.
- Malformed input and duplicate ref names are rejected. Read failures are
  errors, not successful completion of partial input. All successful changes
  are retained; there is no 50-ref truncation.
- Gitaly generates `push_id` for one receive operation and shares it across
  the pre/post callbacks, including web writes. A unique database index
  prevents multiple receipts for that identity.
- A repeated post-receive callback must have the same repository, actor and
  raw changes. Reusing the identity with different data is rejected.
- `APP_SESSION` remains a trace identifier. It does not deduplicate events
  or decide whether web operations need post-processing.

## Before refs change: permissions and new-object rules

Repository access is checked at the entry point. Hook checks additionally
reject missing/blocked users and deploy-key pushes. For code repositories,
branch protection applies to creation, update and deletion: read-only
branches reject writes; protected branches require the effective policy to
permit that actor. Manual branch state takes precedence over inferred
protection state. Hook authorization does not replace web/API permissions.

Rails validates genuinely new objects, not every object reachable from the
new branch tip:

| Rule | Business behavior |
| --- | --- |
| File size | Compare uncompressed blob bytes with the smallest positive platform/repository limit. MB means 1,048,576 bytes. Zero disables that individual limit; fractions remain meaningful. Missing, negative and non-finite limits are errors. |
| Commit message | Match the configured Ruby regex against the complete message, fetching the full value if display metadata is truncated. |
| Email suffix | Require the author's email to match an allowed suffix when enabled. |
| Registered email | Require the author's email to belong to the pusher when enabled. |
| Own commits | Require matching author/committer email that belongs to the pusher when enabled. |

Repository rule enablement and manager exceptions follow
`RepoPushConfig#allow_invoke?`; the platform size limit still applies to
exempt users. There is no 100-commit rejection cap.

Quarantine context is request-scoped. Gitaly enumerates incoming blob/commit
metadata and Rails excludes objects already in the main database, including
resent objects. Without quarantine, traversal excludes all existing refs.
Existing history reused by a new branch is not revalidated against newly
enabled commit rules. Deletions and no-ops introduce no objects. A supplied
quarantine that is missing/unreadable fails validation.

Annotated tags do not make their tag message a commit message: commit rules
apply to genuinely new target commits, not the tag annotation.

Validation has a 50-second budget; RPCs and regex matching use its remaining
time. Invalid rules/objects reject the push; RPC failures/timeouts fail closed.
Details: [push_validation.md](push_validation.md).

## Read-only files and directories

The custom update hook obtains `dirs` from
`/api/v1/internal/authorize/hkupdate` for the affected branch. It checks
branch refs when the repository has read-only paths enabled.

- An update compares old/new trees at file level. Added/modified/copied
  paths, deleted paths and both sides of a move must respect the rules.
  Unchanged protected files do not prevent edits elsewhere.
- A rule protects the exact path and descendants at a `/` boundary.
  `docs` and `docs/` both protect `docs/a.md`; neither matches `docs-other`.
  Rails web-side matching follows the same semantics.
- Creation checks the new tree when a policy applies. Deletion checks the
  old tree: a branch containing protected paths cannot be deleted until
  the applicable rule is removed. A rule for an absent path does not block it.
- `ENABLE_PUSH_CHECKS` defaults to true. Explicit `false`, `0` or `no`
  disables custom update checks; it does not disable Rails `/allowed`.
  Invalid/empty values are initialization errors.

Both custom authorization hooks require a 2xx JSON response with an explicit
integer `result: 0`; missing/null/incorrect values, redirects and damaged
responses reject the operation. Optional policy fields may be absent.
`auth_timeout` must be at least one second; shipped templates use ten seconds.

## After refs change: receipts and ref processing

`/allowed` prepares `GitPushReceipt` with the existing ref target OIDs.
Background commit accounting must use this **pre-write baseline**, because
the repository's current refs have already moved by the time jobs run.

`/post_receive` stores the successful changes, actor, transport, remote IP,
storage, push options and current activity/hook thresholds. It checks that
`perform_later` actually enqueued the job; aborted enqueues also fail.

| Receipt state | Meaning |
| --- | --- |
| `prepared` | Pre-write baseline recorded; no successful-change callback recorded yet. It does not prove Git wrote any refs. |
| `pending` | Actual successful changes persisted; ref processing can be enqueued, running or waiting for recovery. |
| `processed` | Ref processing and durable child-task creation completed. Child tasks may still be queued/running. |
| `missing_pre_receive` | Post-receive data retained without a matching baseline. Requires investigation; no guessed history or automatic normal processing. |

For a code repository, the job refreshes repository-wide caches/default
branch discovery once and records a repository size-refresh task. It then
processes each change with that ref's own OIDs and maintains the required
branch/tag effects: protection initialization, branch metadata, deletion
cleanup, PR refresh, code-owner checks and default-branch refresh.

Each ref's database effects, cursor increment and serialized child jobs
commit together. A failed ref rolls back that transaction; retries resume
from the last checkpoint. The final checkpoint creates shared introduced-
commit work for contribution and signature processing, excluding the baseline
and consuming commits in batches of 200. An ancestry execution failure is
an error; it must not become a force-push flag.

Wiki pushes follow their own subject/object database and backing-repo quotas.
Their receipt schedules one `Git::SyncWikiPushJob` to invalidate the wiki
list cache and synchronize pages, instead of creating code-repository branch
activities. An unavailable wiki repository fails and can be retried.

## Bulk decisions: 10 or more refs

Count changed user branches and tags together, across creation, update and
deletion in the entire successful push. Exclude no-ops and internal refs.
Worker iterations, retries and chunks do not reset the count.

| Setting | Default | At or above the threshold |
| --- | --- | --- |
| `push_event_activities_limit` | 10 | One bulk activity rather than ordinary per-ref activities. |
| `push_event_hooks_limit` | 10 | Suppress the corresponding push/tag webhooks and IM integrations; do not queue them for later delivery. |

These are independent settings snapshotted on the receipt. A bulk summary
contains `ref_count` but does not enumerate commits; its zero commit count
does not mean the push introduced no commits. The complete change record
remains on the receipt. Ordinary webhook commit details are capped at 20,
while `total_commits_count` retains the real count.

CI is dispatched independently per non-deleted branch and follows its own
feature rules; suppressing push activities/hooks does not disable it. PR,
branch/protection metadata, signature and contribution work also remain
independent. Gitskiff does not adopt GitLab's default first-four-refs CI cap.
See [bulk_push_rules.md](bulk_push_rules.md) for the product contract.

## Failure handling, retries and operational meaning

`GitPushTask` is the durable outbox for child ActiveJob payloads.
`Git::PushTaskJob` locks the task, executes it and records `completed_at`;
completed wrappers can be replayed without re-executing the local task.
`processed_at` on a receipt alone is not proof that all child work finished.

The recovery job runs every minute. It re-enqueues pending receipts and
unfinished tasks that were never enqueued or whose last enqueue is older
than ten minutes. Exceptions are recorded; the normal processing/task
wrappers also have Sidekiq retries. For inspection and explicit retry
commands, use [post_receive.md](post_receive.md).

| Failure | Expected result |
| --- | --- |
| Access, policy or incoming-object validation fails | Reject before the relevant ref write; no successful push event for rejected changes. |
| Post-receive ingestion/enqueue fails after changes are stored | Return an error (503 for enqueue failures), keep the receipt and error, recover post-processing; Git refs remain written. |
| Ref processing fails | Roll back that ref's DB effects/checkpoint/task creation, retain earlier checkpoints and retry. |
| Child task execution/enqueue fails | Keep unfinished task and error; retry/recover it independently of the receipt's processed state. |
| Callback never reaches Rails, or fails before successful changes can be persisted | No automatic inference/replay from a prepared receipt; investigate actual Git state. |

Delivery is at least once. Receipt/task locks do not guarantee exactly-once
external network effects or strict completion order across concurrent pushes;
external consumers still need idempotency. Post-receive errors never imply
that already-written refs were rolled back.

Hook access/error logs use UTC timestamps. Failed log writes report the
error and original record to stderr without changing authorization results.

## Code map and related documentation

| Concern | Implementation |
| --- | --- |
| Internal API endpoints | `app/controllers/api/v1/internal/gitaly_controller.rb` |
| Permissions, object rules, read-only policy response | `app/services/git_api/{pre_receive,push_validation,update}_service.rb` |
| Receipt preparation/ingestion and identity | `app/services/git/receive_push_service.rb`, `app/models/git_push_receipt.rb` |
| Ref effects and bulk decisions | `app/jobs/git/post_receive_job.rb`, `app/services/git/push_service.rb` |
| Durable tasks and recovery | `app/models/git_push_task.rb`, `app/jobs/git/{push_task,recover_pushes}_job.rb` |
| Shared commit accounting and wiki synchronization | `app/jobs/git/{push_commits,sync_wiki_push}_job.rb` |
| Custom hooks and read-only checks | `golang/git-hook/cmd/`, `golang/git-hook/internal/auth/result.go` |
| Gitaly hook lifecycle and ancestry RPC | `golang/gitaly/internal/gitaly/hook/`, `golang/gitaly/internal/gitaly/service/commit/isancestor.go` |

- [Object validation](push_validation.md): incoming-object scope and rules.
- [Post-receive delivery](post_receive.md): receipt/outbox operation, deployment,
  regression commands and opt-in real bulk HTTP measurement.
- [Bulk push rules](bulk_push_rules.md): activity and hook product contract.
- [Hook hardening](git_hook_hardening.md): audit findings and regression mapping.
- [Hook build/install](../golang/git-hook/docs/development-guide.md) and
  [configuration](../golang/git-hook/docs/config.md): generate runtime YAML,
  configure matching internal secrets and deploy matching binaries/workers.

The test suite includes actual web callbacks and an opt-in 1482-branch HTTP
case for shared and new history. A successful isolated run is not a production
latency, memory or concurrent-worker SLA; collect those measurements on the
target deployment separately.
