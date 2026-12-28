# Pull request reviews

> The user-facing rules of this document are also the user manual's `pull_request_reviews` page (`/manual/<page>`, text in `config/locales/manuals.*.yml`). A rule change updates both.

Review verdicts are **computed, never stored**. Two tables:

| Table | Holds |
|---|---|
| `pr_reviewers` | Who reviews a pull request (PR × reviewer). A code owner duty (`code_owner_duties.pr_reviewer_id`) hangs off the row. No verdict, no creator rows — the creator is `pull_requests.author_id`. |
| `pr_reviews` | One row per submitted review, only ever appended: `author_id`, `state` (`approved` / `changes_requested` / `commented` / `dismissed` — there is no draft state; a review exists once it is submitted), `review_head_sha` (the head it was given for), `root_comment_id` (the summary, a regular PR comment), `dismissed_by_id` (dismissed rows). |

## Rules that always apply

- **PR reviews**: verdicts are computed from append-only `pr_reviews` rows, never stored; `pr_reviewers` is only the assignment. Never add a stored result or rewrite a review — read [docs/design/pull_request_reviews.md](pull_request_reviews.md) before changing reviews, the review gate or the `outdate_pr_rereview` toggle.

## The verdict

`PrReviewable#review_verdicts` (one query) gives `{ reviewer user_id => 'approved' | 'changes_requested' }`:

- Only assigned reviewers count. A removed reviewer's reviews stay in the timeline but never count.
- A reviewer's verdict is their **latest `approved` / `changes_requested` / `dismissed`** review. `commented` reviews are remarks: commenting after approving keeps the approval. A dismissed latest review means "not reviewed".
- With the repository's `outdate_pr_rereview` feature toggle (Feature Toggles page, "Require re-review after new commits", off by default) a review counts only when its `review_head_sha` equals the head being compared. A push then turns every reviewer back to "not reviewed"; they review the new head again. With the toggle off the sha plays no part.
- The head compared defaults to `diff_refs.head_sha`; the merge gate passes the commit it merges (`MergeService#validate_review_requirement!`), the same head as the CI gate.

The gate (`current_check_state`, `review_poll_passed?`): any `changes_requested` blocks; approvals ≥ the branch policy's `required_approval_count`; every code owner reviewer approved. `pull_requests.check_state` is its cached projection (list filtering) — refreshed by `refresh_check_state!` / `sync_check_state!` (the latter announces `pull_request.recheck_requested` when an approved PR falls back). It is refreshed after a review, a dismissal, a push (`ReloadDiffsService`), a protection policy change and a toggle switch (`UpdateFeatureTogglesService`).

"Superseded" (an earlier verdict of the same author) is computed (`PrReview.latest_verdict_ids`), never written.

## Writing reviews

- `PullRequests::ReviewSubmitService` (Web "Finish your review", API v2 `POST .../reviews`, MCP `review_pull_request`) appends a review. Approve / request changes take the head the reviewer looked at — the form carries the page's head (`head_sha`), the API and MCP take `commit_id`. An older head is refused (Web 409 with the current head → the form asks to confirm and resubmits for it; API 409 `conflict` with `error.details.head_sha`). Without it the current head is used. Comments are not compared.
- `ReviewService#dismiss` appends a `dismissed` review: the reviewer withdrawing their own verdict, or a repository admin anyone's.
- The summary is a regular comment (mentions, activity and the comment count work as usual); the timeline renders it inside the review entry (`ConversationService`, `_conversation_review`).

Nothing rewrites a review: there is no reset, no admin "approve all", no stored result.
