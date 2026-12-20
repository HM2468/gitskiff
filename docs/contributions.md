# Profile collaboration activity

The profile Contributions calendar is a query over `events`. Its label
describes collaboration activity. One qualifying, visible event counts as one activity;
counts describe platform activity, not work volume or code output.

The actor and platform timestamp determine attribution. Importing someone
else's commit history does not backfill their calendar. Push events use the
receipt timestamp, so queue delays cannot move activity to another day.
Existing push compression is unchanged: fewer than 10 refs are normally
recorded separately, while 10 or more become one bulk activity (the instance
threshold is configured by `limits.bulk_push_refs_threshold`, which also
controls push hook suppression). Internal PR refs and no-op updates do not
count. Receipt transactions/checkpoints make retries idempotent.

Counted operations are repo creation/transfer/clear/delete; branch/tag push;
ticket creation/state change/delete; PR creation/close/reopen/merge; user
comments/replies; and knowledge base document creation/update/delete.
Membership, follow, notification, CI and internal system effects do not count.
Deleted or inaccessible targets are excluded; deleted-object counts are not
permanent. Current object permissions apply to both viewer and profile owner,
including revoked repo grants and changes from public to private.

`Activities::VisibleScope` supplies the same SQL scope for the calendar,
year menu and profile activity list. No Git history or statistics job is
needed for these queries. The calendar and daily details accept an IANA
`timezone` (default: instance timezone). Current year means the last twelve
months through today; historical years are January 1 through December 31.
Responses contain `from`, `to`, `timezone`, `total` and a sparse ISO-date
`contributions` map. Clients fill absent dates with zero and exclude padding
cells. Clicking a day filters the activity list; clicking it again clears
the filter. The activity list paginates normally.

## Rollout

1. Run `bin/rails db:migrate`. This drops the old `contributions` table and
   the unused `repo_contributions` table.
2. Verify calendar counts against daily details with different viewers.

There is no historical contribution data to preserve. No backfill or old
queue compatibility is provided; creation activities are recorded by the
normal creation path, including quiet demo tickets.

`general.show_contribution_calendar` (default true) hides the calendar and
disables its two endpoints when false. Activity recording and the feed remain
active. Event history is independent of notification retention; no new event
cleanup policy or daily counter cache is introduced.

The old `contributions` table, model, statistics job, parsing helpers and
backfill task are removed. So is `repo_contributions` (`RepoContribution`), a
per-repository contribution-ranking table from the same era that nothing has
written or read since the calendar moved to events. `Git::ProcessCommitMessagesJob` retains
commit-author attribution for ticket
commands and PR references; its business checkpoints live separately from
the calendar. GPG processing and repository Insights remain unchanged.

Design source: Joplin note `fcde12d0fffd4bcb86def81dc656d303` (2026-11-14).
No Gitea source code is copied; its activity model is the conceptual reference.
