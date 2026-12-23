# Push event delivery through Rails

Lifecycle and business rules: [Git hook business logic](git_hooks.md).

Gitaly calls signed `POST /api/v1/internal/post_receive` with the **complete
successful** `changes`, actor, storage, transport, remote IP and push options.
This includes SSH/HTTP pushes and web writes through UpdaterWithHooks.

## Receipt and queue contract

Gitaly generates a UUID for each receive operation and preserves it between
pre-receive and post-receive, including web operations that construct their
hook payload twice. It is independent of the gates' `APP_SESSION` trace ID.

After successful `/allowed` validation, Rails prepares a `GitPushReceipt`
with the pre-write ref target OIDs. This snapshot lets asynchronous processing
find introduced commits even after refs have moved: it must not use
`--not --all` against the already updated repository. Only target OIDs are
stored; commit history is not traversed during receipt preparation.

`/post_receive` stores the actual successful changes without a ref limit
(`mark_pending!`), then calls `Git::PostReceiveJob.perform_later(receipt.id)`
once for that push (`enqueue!`).
The configured ActiveJob adapter owns the Sidekiq serialization and enqueue
command. Partial rejection is represented by the successful subset received
from Gitaly, not by the earlier proposed changes.

An enqueue exception or aborted enqueue returns HTTP 503 with
`reference_counter_decreased: false`. The pending receipt retains all changes
and the error. Git has already changed refs at this point: a post-receive
failure does not roll back the push. Repeated callbacks with the same push ID
are safe; different changes or a different repository under that ID are rejected.
If a pre-write snapshot is missing, the received changes are retained with
`missing_pre_receive` status and require investigation instead of guessing
which history was introduced.

## Processing and compensation

The job makes one bulk decision for the entire push, using
`limits.bulk_push_refs_threshold` recorded on receipt. The default is 10, inclusive, counting
branch/tag creations, updates and deletions together. No-ops and internal
refs do not count. See [bulk push rules](bulk_push_rules.md).

Repository-wide cache invalidation, default-branch discovery and size refresh
are scheduled once. Each ref's database effects, activity/notification and
child jobs are committed with its cursor checkpoint. Child ActiveJobs are
serialized into `GitPushTask` rows in the same database transaction and later
enqueued with standard `perform_later`. A worker crash or Redis outage cannot
commit a ref checkpoint while losing its child-job payloads.

At the bulk push threshold the job creates one summary without enumerating
commit history for per-ref activities. The same decision suppresses
push/tag webhook and IM deliveries. Branch synchronization, protection policy,
PR refresh, code-owner checks and CI stay independent. CI has its own durable
per-branch trigger, avoiding a dependency on the suppressed activity. Signature
and contribution work traverses the union of introduced history once per push,
excluding the pre-write snapshot and processing commit work in batches of 200.
Ordinary webhook details contain at most the newest 20 introduced commits,
along with the true total. New branches reusing existing history have none.

`Git::RecoverPushesJob` runs every minute, re-enqueuing pending receipts and
unfinished tasks whose last enqueue is absent or more than ten minutes old.
A receipt still `prepared` after an hour (`PREPARED_TIMEOUT`) is discarded
(`GitPushReceipt.discard_prepared_older_than!`): its post-receive callback
never arrived, and nothing records which refs, if any, succeeded, so it is
never replayed.
`status: processed` / `processed_at` (`mark_processed!`) means ref processing
and durable task creation finished; it does not mean all child tasks have
completed. Check `receipt.tasks.where(completed_at: nil)` for outstanding work.
A receipt whose repository was deleted before processing — or whose subject
type no longer exists — ends as `status: discarded` (`discard!`) and is not
re-enqueued. `Git::PushReceiptCleanupJob` runs daily and deletes the ended
receipts (`GitPushReceipt::ENDED_STATUSES`: `processed`, `discarded`,
`missing_pre_receive`) with their tasks once they are 30 days old
(`RETENTION`); pending and prepared receipts stay.

The status is moved only through the model's named transitions —
`mark_pending!`, `enqueue!`, `mark_processed!`, `discard!`,
`mark_missing_pre_receive` and the class-level
`discard_prepared_older_than!` — never an `update(status:)` from a job or a
service; the vocabulary is `GitPushReceipt::STATUSES`. The recovery and
cleanup jobs read the status (the `pending` and `ended` scopes), not
`processed_at`.
For a specific failed receipt, inspect and retry from a Rails console:

```ruby
receipt = GitPushReceipt.find(receipt_id)
receipt.attributes.slice('push_id', 'status', 'cursor', 'last_error', 'raw_changes')
receipt.tasks.where(completed_at: nil).pluck(:id, :task_key, :last_error)
receipt.enqueue!
```

The receipt lock/checkpoints and completed task locks prevent duplicate local
effects when callbacks or queue messages repeat. Delivery is **at least once**:
external consumers still need their existing idempotency keys. Prepared-only
receipts are not automatically replayed, because a missing post-receive callback
does not prove which proposed refs actually succeeded. A request that never
reaches Rails cannot be recovered from a Rails-only receipt automatically.

## Web writes and deployment

Repository edits/conflict resolution no longer enqueue PostReceiveJob in the
web process. Branch/tag services no longer create duplicate push activities.
Release publication retains its separate release activity. APP_SESSION remains
available for tracing, with no post-receive dedup lock.

The custom Go post-receive Redis client, hand-written Sidekiq envelope,
`branch_limit` truncation and post-receive configuration are removed. A no-op
executable drains stdin so existing installed hook symlinks remain valid.

Apply the schema migration and deploy Rails workers, rebuilt Gitaly /
gitaly-hooks and the rebuilt custom hooks together. Restart Gitaly and Sidekiq.
Old per-ref queue messages use a different job signature; drain the old queue
before switching. This change includes no historical-data backfill.

## Verification

```sh
bin/test test/jobs/git/post_receive_job_test.rb \
  test/integration/api/v1/internal/gitaly_test.rb \
  test/integration/git/post_receive_test.rb
```

Tests cover 51 untruncated refs, queue exceptions/aborted enqueue, recovery,
per-ref rollback/resumption, repeated child execution, real refs/objects at
9/10/11 mixed changes, configurable unified activity/hook threshold, per-branch CI,
27 introduced commits with 20 payload details, PR refresh and branch deletion.
The web branch case exercises actual UpdaterWithHooks callbacks, including
one shared push identity, exactly one receipt/job and no repeated effects on
replay. Gitaly must be able to remove quarantine directories in the isolated
test storage. If a managed workspace denies directory deletion, use a separate
writable test storage and set the same `GITSKIFF_REPOS_PATH` in Rails and
`storage.path` in Gitaly. Keep the isolated test database and ports; do not
redirect tests to development/demo repositories. The real web case passed
with this layout; direct-ref/signed-callback tests alone do not replace it.

### Optional bulk HTTP measurement

With the isolated integration Gitaly, Rails callback server and HTTP gate
configured for the same test storage/token, run:

```sh
BULK_PUSH_ACCEPTANCE=1 BULK_PUSH_REFS=1482 BULK_PUSH_GATE_PORT=9996 \
  bin/test test/integration/git/post_receive_test.rb -i /bulk_HTTP/
```

The opt-in case performs real HTTP pushes of 1482 branches sharing existing
history, then 1482 branches each introducing a distinct commit. It verifies
complete receipts, branch records, bulk activities and independent CI tasks,
executes every durable child task and samples the repository page during
processing. `tmp/bulk-push-acceptance.json` contains push, dispatch and serial
task-drain durations and page response samples. It measures `perform_now`
execution of durable tasks in the test process, not production Sidekiq
concurrency or external delivery throughput. It makes no timing assertion;
record process RSS separately on a host with profiling permission.
