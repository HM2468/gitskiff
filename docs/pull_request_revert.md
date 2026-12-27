# Pull Request Revert

A merged pull request can be reverted with a new pull request
(`Repos::PullRequests::RevertService`), whichever way it was merged.

## What a merge records

`pr_infos.merged_base_sha` is the target tip before the merge and
`pr_infos.merged_commit_shas` every commit the target gained (`base..tip`,
oldest first; the last one is where the pull request landed). Only a merged
pull request with a recorded range is revertible.

| Merge | base | tip |
|---|---|---|
| Web merge, squash, rebase | the tip read before merging, passed to Gitaly as `expected_old_oid` | the new commit |
| Pushed outside, with a merge commit of the head | its first parent | the merge commit |
| Pushed outside, fast-forward | the push's old revision | the pull request head |

A force push that leaves base outside the tip's history records no range.

## Writing it reliably

Git and the database cannot commit together, and a failed RPC does not mean the
branch stayed (post-receive runs after the update). So:

1. `PullRequests::MergeIntent.record!` saves `{base, tip, method, user_id}` in
   `pr_infos.merge_intent` **before** the branch moves. If it fails, the merge is
   not applied.
2. The branch moves with a compare-and-swap on base.
3. `PullRequests::FinalizeMergeService` — the only place a pull request becomes
   merged — checks that the tip is in the target branch and writes the range and
   the state in one transaction. It is idempotent.

It is called by the merge itself (also after an RPC error), by the post-receive
refresh (`RefreshService`) and by `PullRequest::SettleMergeIntentsJob` (every
five minutes, for intents older than that), which drops an intent whose tip
never landed.

Squash merges fast-forward the target with `UserFFBranch`, so they run the hooks
like the other methods.

## The revert pull request

1. A branch `revert-pr-<iid>` (`-2`, `-3` … when taken) is created **at the
   tip**, not at the current target.
2. `UserRevert` with `base_commit_id` adds one commit whose tree is the tree of
   base. Only the whole contiguous range can be reverted; commits cannot be
   picked.
3. The pull request is opened from that branch into the original target, with
   `revert_id` set server-side. If this fails the branch is deleted.

Because the revert is written where the pull request landed, creating it never
conflicts. Its merge base is the tip, so later changes to the same lines appear
as ordinary conflicts of the new pull request.

Refused: no recorded range, no permission (Repo Developer), target branch gone or
rewritten, nothing left to revert, or an open or merged revert already exists.
Closed tickets are not reopened.
