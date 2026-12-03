# Bulk Push Product Rules

> The user-facing rules of this document are also the user manual's `bulk_pushes` page (`/:username/home/manual/<page>`, text in `config/locales/manuals.*.yml`). A rule change updates both.

Decision date: 2026-11-13.
Status: implemented through Rails push receipts and post-receive jobs.
See [Git hook business logic](git_hooks.md) for the complete lifecycle.

Gitskiff adopts GitLab-style bulk activity and push-hook handling with a
default threshold of **10 changed refs per push**. The threshold is inclusive:
**10 or more refs triggers bulk handling**. This supersedes the earlier design
that used “more than 10”.

## Counting refs

- Count changed user branch and tag refs together (`refs/heads/*` and
  `refs/tags/*`). Include creations, updates, and deletions; exclude unchanged
  refs, symbolic remote-tracking refs such as `origin/HEAD`, and internal refs
  such as pull-request refs.
- Count once per actual Git push, across the full ref change set. Worker
  batches, RPC boundaries, and retries must not change the count or decision.
- Each ref retains its own name, old object ID, and new object ID. Never apply
  one branch's object IDs to the other refs in a batch.
- Ordinary authorization and protection checks still apply. Rejected changes
  must not be reported as successful updates; an entirely rejected push
  creates no successful push activity.

## Default behavior

| Behavior | 1–9 changed refs | 10 or more changed refs |
| --- | --- | --- |
| Receive authorized objects and ref changes | Normal | Normal |
| Push activity | Normal individual ref activities | One bulk push summary |
| Push/tag-push webhooks and integrations governed by the push-hook limit | Normal configured delivery | Skip delivery |
| Complete ref change audit | Preserve | Preserve |
| CI, PR refresh, signatures, contribution statistics | Their own feature rules | Their own feature rules; batch and deduplicate work |

The threshold controls derived activities and hooks, not whether Git accepts
the refs. It does not disable branch protection or integrity checks.

## Bulk activity and notifications

Create one summary showing the actor, repository, and number of changed refs.
Do not create ordinary activity records or expand commit histories separately
for every ref in that push. Activity-derived notifications use this summary
instead of producing one notification per branch. Independent business-event
notifications continue to follow their own rules.

The bulk activity's Events API representation follows GitLab's summary shape:

- `ref_count`: the actual number of changed refs.
- `commit_count`: `0`, meaning the summary does not enumerate commits.
- `commit_from`, `commit_to`, `ref`, and `commit_title`: `null`.

The summary does not replace the complete audit record of ref names and object
IDs. A zero summary commit count does not mean no commits were introduced.

## Hooks and commit details

At or above the bulk push threshold, skip the corresponding push/tag-push webhooks
and integrations governed by that limit. They are not deferred for automatic
delivery later. Document this behavior wherever push hooks are configured.

For ordinary push webhook payloads, include details for at most the newest
20 introduced commits and retain the actual `total_commits_count`. Creating
a branch without introducing commits produces an empty `commits` array;
do not substitute arbitrary recent branch history.

One setting controls both bulk activity and corresponding hook suppression:
`limits.bulk_push_refs_threshold`, default `10`; bulk handling applies when
count `>=` threshold. It is available in System settings → Limits.

The Go Git hook reports the complete change set without a ref-count cutoff.
Rails reads the runtime setting and snapshots it when receiving each push.
The default `10` is defined in `SystemSetting::Registry`, not in the Git hook.
Changing the setting affects new receipts; retries retain their original threshold.
Gitskiff intentionally uses an inclusive comparison; do not
copy GitLab's “above the limit” comparison unchanged.

## Necessary post-processing

CI/pipeline evaluation, PR refresh, signature processing, contribution
statistics, branch metadata, and protection policy synchronization remain
independent of activity and webhook suppression. Do not use the bulk summary
as their only input: it omits the individual refs they need.

Process the original push change set in batches. Perform repository-wide
cache invalidation and refresh once where possible; deduplicate shared commit
work and in-flight tasks, with bounded concurrency. Preserve branch-specific
effects and make retries safe, including partial batch failures. Skipping
history scans must not lose commits unique to a new branch.

## Boundaries and acceptance criteria

- 9 branch changes: normal activities and configured hooks.
- Exactly 10 or 11 branch changes: all authorized refs received, one bulk
  activity, and no corresponding push hooks delivered.
- 6 branch plus 4 tag changes: bulk behavior, because the combined count is 10.
- Creation, update, and deletion each contribute one changed ref; unrelated
  internal refs and no-op updates do not contribute.
- Splitting one push into worker chunks does not restore ordinary activities
  or hooks. Retrying a chunk does not duplicate the summary or side effects.
- Separate client pushes are evaluated separately. For example, migrating
  1482 branches in pushes of 25 produces one summary for each such push,
  rather than one summary for the entire migration.
- Test that changing the single threshold changes both behaviors together, along with mixed refs,
  force pushes, concurrent pushes, partial rejection, and task retries.
- Verify complete destination refs/object IDs, required post-processing,
  audit records, and protection behavior. Measure push response time and
  background completion time separately.

## References

- [GitLab bulk push activities](https://docs.gitlab.com/administration/settings/push_event_activities_limit/)
- [GitLab push webhook events](https://docs.gitlab.com/user/project/integrations/webhook_events/#push-events)
- [GitLab post-receive API](https://docs.gitlab.com/development/internal_api/#postreceive)

These sources explain the reference behavior. Gitskiff's approved default is
10 with the inclusive boundary specified above; this document does not claim
that all GitLab internals or CI policies are reproduced.

Implementation and recovery: [Rails post-receive delivery](post_receive.md).
