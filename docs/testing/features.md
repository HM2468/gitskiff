# Gitskiff Features and Test Coverage

Every user-facing feature of Gitskiff, grouped by module, with its entry
points (Web routes / API v2 operations) and the test files that cover it.
The TODO list at the end collects the coverage gaps and known feature gaps.

`bin/rails features:check` keeps this file honest: every test file named here
must exist, every file of `test/integration_plan.rb` must be named here, and
every API v2 `operationId` must appear here. Update this file in the same
change that adds a feature, an API operation or a test file.

**Status legend**

| Mark | Meaning |
|------|---------|
| ✅ | Covered: the main path and the key error / permission cases are tested |
| ⚠️ | Partially covered: some entry points or cases are untested (see notes) |
| ❌ | Not covered by any test |

Coverage is judged on behaviour, not lines: an API test covers the service
behind a Web page too, but the Web controller / view itself is only covered
when a test requests the page. Line coverage (`--coverage`) is intentionally
not collected — see TODO.

Paths below are relative to the repository root; `R` = a repository
(`/:namespace/:repo` on the Web, `/namespaces/{namespace_path}/repos/{repo_path}`
in API v2), `T` = a team.

---

## 1. Accounts and authentication

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Sign up, log in / out, email confirmation, password reset (Devise) | `/signup`, `/login`, `/verification`, `/password` | — | `test/integration/accounts/auth_test.rb`, `test/integration/admin/system_settings_test.rb` (sign-up switch) | ✅ |
| Profile: account info, username change, avatar, initial branch, password | `/:user/settings`, `…/password`, `…/initial_branch` | — | `test/integration/accounts/profile_test.rb` (account info, username change, avatar in MinIO, initial branch, password change) | ✅ |
| Emails: add, remove, set role, resend confirmation | `/:user/settings/emails` | — | `test/integration/accounts/keys_test.rb` (add / remove, roles, resend; the confirmation mail and its link reach the new address, the bound notice both addresses) | ✅ |
| SSH keys | `/:user/settings/keys` | — | `test/integration/accounts/keys_test.rb`, `test/integration/git/ssh_test.rb` | ✅ |
| GPG keys and commit signature verification | `/:user/settings/keys` | — | `test/integration/accounts/keys_test.rb` (import, fingerprint, email check), `test/jobs/gpg_signature_jobs_test.rb` (signed push, key add / remove, email confirm, signed tags, tampered signatures, subkeys, `MAX_SIGN_NUMBER`) | ✅ |
| Personal access tokens (create / revoke, scopes) | `/:user/settings/access_tokens` | all operations | `test/integration/accounts/profile_test.rb`; token use: every API test, `test/integration/git/http_push_pull_test.rb` | ✅ |
| Authorized OAuth applications (list / revoke) | `/:user/settings/applications` | — | `test/integration/oauth_authorization_flow_test.rb` | ✅ |
| Notification preferences | `/:user/settings/notifications` | — | `test/integration/accounts/profile_test.rb`, `test/integration/notifications/inbox_test.rb` | ✅ |
| User deletion (anonymization) | admin | — | `test/integration/accounts/keys_test.rb` (`Users::DestroyJob`) | ✅ |
| Public profile, events, contribution calendar | `/profile/:username` (+ `/events`, `/contribution_calendar`, `/contribution_years`) | — | `test/integration/accounts/public_pages_test.rb` (email shown to signed-in users only) | ✅ |
| UI locale switch | `PATCH /locale` | — | `test/integration/accounts/public_pages_test.rb` (email shown to signed-in users only) | ✅ |
| Page templates print no comment text | all pages | — | `test/views/view_comment_test.rb` | ✅ |

## 2. User home

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Current user | — | `getCurrentUser` | `test/integration/api/v2/users_test.rb` | ✅ |
| My tickets (involved / assigned / created …, counts, namespace filter) | `/:user/home/tickets` | `listUserTickets` | `test/integration/api/v2/users_test.rb`, `test/integration/accounts/home_pages_test.rb` (Web: created / collaborating scopes; the namespace filter is API only) | ✅ |
| My pull requests (scopes, review-by-me, counts) | `/:user/home/pull_requests` | `listUserPullRequests` | `test/integration/api/v2/users_test.rb`, `test/integration/accounts/home_pages_test.rb` (Web) | ✅ |
| Activity feed (cursor paging, team scope) | `/:user/home` | `listUserEvents` | `test/integration/api/v2/users_test.rb` | ✅ |
| My teams / my repos pages | `/:user/workspaces`, `/:user/home/repos` | — | `test/integration/accounts/public_pages_test.rb` (email shown to signed-in users only) | ✅ |
| Inbox: threads, open marks read, mark all read, mute | `/:user/home`, `…/inbox/*` | — | `test/integration/notifications/inbox_test.rb` (create + mark read), `test/integration/accounts/home_pages_test.rb` (mute / unmute) | ✅ |
| Header quick navigation menu: recently visited workspaces and repositories, current names and access | `/quick_navigation_menu` | — | `test/integration/quick_navigation_menu_test.rb` | ✅ |
| In-app API docs (Swagger UI) | `/api_docs` | `GET /api/v2/openapi.json` | Spec content: `test/integration/api/v2/openapi_spec_test.rb`; page and per-tag embedded spec: `test/integration/accounts/home_pages_test.rb` (Swagger UI JS not covered) | ✅ |

## 3. Namespaces

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| List / show namespaces (own user + teams, roles, case-insensitive) | `/namespaces` | `listNamespaces`, `getNamespace` | `test/integration/api/v2/namespaces_test.rb` | ✅ |
| Repos of a namespace (visibility, sort, search, foreign namespaces hidden) | team / user home | `listNamespaceRepos` | `test/integration/api/v2/namespaces_test.rb` | ✅ |
| Path availability, namespace update, user search | `/namespaces/:available`, `/namespaces/:id/update`, `/system/users` | — | `test/integration/namespaces/web_test.rb`; namespace dropdown JSON (`GET /namespaces`) untested | ✅ |
| Path history of a namespace ([path_history.md](../design/path_history.md)): a team path or username change keeps the old addresses resolving for git, renaming back drops the alias it takes over, an address still owned is refused, a destroyed owner releases its addresses | `T/settings` (path), `/:user/settings` (username) | — | `test/integration/path_history_test.rb` | ✅ |

## 4. Repositories: lifecycle and settings

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Create repo (personal / team, README init) | `/repos/new`, `/repos/check_path` | `createNamespaceRepo` | `test/integration/api/v2/namespaces_test.rb`, `test/integration/api/v2/repo_lifecycle_test.rb`, `test/integration/repos/settings_web_test.rb` (Web form, `check_path` incl. path format) | ✅ |
| Migrating repositories from another host: a client-side script, the server has no import ([repo_migration.md](../operations/repo_migration.md)) | `script/migrate-repos` | `createNamespaceRepo` | `test/integration/api/v2/repos_test.rb` (repository creation) | ⚠️ the script has no automated test |
| Basic info, visibility, features (squash, rebase, read-only, web edit, …), archive | `R/settings/basic`, `…/features`, `…/visibility`, `…/archive` | — | `test/integration/repos/settings_test.rb`, `test/integration/git/push_rules_test.rb` (archived repo rejects push) | ✅ |
| Transfer, old-path redirect, delete (Web only) | `R/settings/danger`, `R/settings/transfer` | — | `test/integration/repos/transfer_test.rb`, `test/integration/path_history_test.rb` (repository rename keeps the old address for git; a transfer drops the repository's aliases and is refused onto an old one) | ✅ |
| Members ([repo_permissions.md](../design/repo_permissions.md)) | `R/settings/members` | `listRepoMembers` | `test/integration/api/v2/repos_test.rb`, `test/integration/repos/settings_web_test.rb` (Web add / remove, candidates) | ✅ |
| Branch protection (rules, batch protect, toggle, approvals) | `R/settings/branch_protection` | — | `test/integration/repos/settings_test.rb` (batch protect), `test/integration/git/http_push_pull_test.rb` (push rejected), `test/integration/api/v1/internal/gitaly_test.rb`, `test/integration/pulls/merge_methods_test.rb`, `test/integration/repos/protection_hooks_web_test.rb` (Web CRUD, toggle through the model's `activate!` / `disable!`, a failed sync handed to `Repos::SyncBranchProtectionJob`, exceptions) | ✅ |
| Repo webhooks (CRUD, test, deliveries, redeliver) | `R/settings/web_hooks` | — | `test/integration/git/http_push_pull_test.rb` (push event delivered), `test/integration/repos/web_writes_test.rb` (redeliver), `test/integration/repos/protection_hooks_web_test.rb` (Web CRUD, test event, deliveries) | ✅ |
| Deploy keys | `R/settings/deploy_keys` | — | `test/integration/git/lfs_test.rb` (SSH LFS download-only), `test/integration/repos/settings_web_test.rb` (Web add / toggle / remove) | ✅ |
| Push rules | `R/settings/push_rules` | — | `test/integration/git/push_rules_test.rb` | ✅ |
| Read-only files | `R/settings/readonly_files` | — | `test/integration/repos/web_writes_test.rb` (rules, Web edit and merge blocking) | ✅ |
| Push refused when it adds an LFS pointer whose object was not uploaded to the repository | git push, Web writes | — | `test/integration/git/lfs_test.rb`, `test/services/git_api/push_validation_service_test.rb` | ✅ |
| LFS files list | `R/lfs_files` | — | `test/integration/git/lfs_test.rb` (objects with paths / branches / sizes, everyone who can read the repository, lfsd outage handling, links keyed by `repos.id` so team / repository renames keep them, deletion unlinks them) | ✅ |

## 5. Code browsing

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Repo summary (counters, languages, clone URLs) | `R` | `getRepo` | `test/integration/api/v2/repos_test.rb` | ✅ |
| Directory tree, latest commit per entry | `R/tree/*`, `R/logs_tree/*` | `getRepoTree`, `getRepoLogsTree` | `test/integration/api/v2/repos_test.rb`, `test/integration/repos/code_pages_test.rb` (Web) | ✅ |
| Ref switcher, file search | `R/refs`, `R/files/search` | `listRepoRefs`, `searchRepoFiles` | `test/integration/api/v2/refs_test.rb`, `test/integration/api/v2/repos_test.rb` | ✅ |
| File view, raw, LFS download | `R/blob/:id`, `R/raw/:id`, `R/lfs/:oid/download` | `getRepoContents` | `test/integration/api/v2/repos_test.rb`, `test/integration/repos/blame_test.rb` (blob page renders), `test/integration/git/lfs_test.rb`, `test/integration/repos/code_pages_test.rb` (raw text / binary bytes) | ✅ |
| Code search in one repository, a result opening the file on its line with the query marked (git-grep, no index, Web only; bounded: 5 running site-wide, one per user, 5 s, 100 matches) | `R/search?ref=&q=&case_sensitive=` | — | `test/integration/repos/code_search_test.rb` | ✅ |
| Blame | `R/blame?ref=&path=` | `getRepoBlame` | `test/integration/repos/blame_test.rb` | ✅ |
| Edit files on the Web: new, edit, preview, upload | `R/new_file`, `R/blob/:id/edit`, `R/upload_files` | `createRepoCommit` | `test/integration/api/v2/repos_test.rb` (commit API), `test/integration/repos/web_edit_test.rb` (forms, preview, stale edit, push rights, protected branch) | ✅ |
| Commit list and detail | `R/commits`, `R/commit/:sha`, `R/commit_file` | `listRepoCommits`, `getRepoCommit` | `test/integration/api/v2/repos_test.rb`, `test/integration/repos/code_pages_test.rb` (Web), `test/javascript/anchor_links_test.mjs` (same-page anchors scroll without a reload) | ✅ |
| Compare refs | `R/compare/*`, `R/diffs/*` | `compareRepoRefs` | `test/integration/api/v2/repos_test.rb`, `test/integration/repos/code_pages_test.rb` (Web compare and diff endpoints) | ✅ |
| Insights: traffic, contributors, activity, languages | `R/insights/*` | — | `test/integration/repos/insights_test.rb` | ✅ |
| Markdown rendering, sanitizing, code highlighting | everywhere | — | `test/lib/markdown/sanitizer_test.rb`, `test/integration/team_tickets_show_test.rb` | ✅ |
| Mermaid diagrams in Markdown ([mermaid_rendering.md](../frontend/mermaid_rendering.md)): drawn in the browser, styles included, external resources refused | Markdown bodies | — | `test/lib/markdown/rendering_test.rb`, `test/javascript/mermaid_source_test.rb` | ✅ |

## 6. Branches, tags and releases

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Branches: list, create, rename, delete | `R/branches` | `listRepoBranches`, `createRepoBranch`, `getRepoBranch`, `renameRepoBranch`, `deleteRepoBranch` | `test/integration/api/v2/refs_test.rb`, `test/integration/git/http_push_pull_test.rb`, `test/integration/repos/refs_pages_test.rb` (Web list, ahead / behind, create, delete; rename is API only), `test/models/branch_test.rb` (the branch-sync lock: one sync at a time, released by its holder only) | ✅ |
| Restore a deleted branch | `R/branches` | — | `test/integration/repos/settings_test.rb` | ✅ |
| Tags: list, create, update message, delete (Web only), archive download | `R/tags` | `listRepoTags`, `createRepoTag`, `getRepoTag`, `updateRepoTag` | `test/integration/api/v2/refs_test.rb`, `test/integration/git/http_push_pull_test.rb`, `test/integration/repos/web_writes_test.rb` (Web delete), `test/integration/repos/refs_pages_test.rb` (Web list / form, zip and tar.gz archives, upload failure, 404 for outsiders) | ✅ |
| Releases: list, create, edit, delete (Web only) | `R/releases` | `listRepoReleases`, `createRepoRelease`, `getRepoRelease`, `updateRepoRelease` | `test/integration/api/v2/refs_test.rb`, `test/services/releases_create_service_test.rb`, `test/integration/repos/web_writes_test.rb` (Web create / edit / delete) | ✅ |
| Release source archives in MinIO | — | — | `test/integration/release_archive_minio_test.rb` | ✅ |
| Release attachments | release form | `listReleaseAttachments`, `createReleaseAttachment`, `getReleaseAttachment`, `updateReleaseAttachment`, `deleteReleaseAttachment` | `test/integration/api/v2/attachments_test.rb` | ✅ |

## 7. Pull requests

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| List, filter, search, sort | `R/pulls` | `listPullRequests` | `test/integration/api/v2/pulls_test.rb`, `test/integration/pulls/web_pages_test.rb` (Web tabs, search, sort, author / label filters) | ✅ |
| Create, edit, close, reopen, draft, labels | `R/pull/new`, `R/pull/:iid` | `createPullRequest`, `getPullRequest`, `updatePullRequest` | `test/integration/api/v2/pulls_test.rb`, `test/integration/pulls/web_pages_test.rb` (Web forms, reader denied), `test/integration/pulls/state_transitions_test.rb` (push-time close on a gone target branch, the close a branch deletion brings about, `state_event` moves, the state scopes / tab counts / list order reading the state column) | ✅ |
| Linked tickets: the repository's bound tickets — sidebar dropdown, new-PR form, body / commit mentions; merge can resolve them ([ticket_system.md](../design/ticket_system.md#repository-binding-and-pull-request-links)) | `R/pull/:iid`, `R/pull/new` | `related_ticket_ids` on `createPullRequest` / `updatePullRequest`, `tickets` on `getPullRequest` | `test/integration/pulls/ticket_links_test.rb` (linkable / readable rules, full-set sync, sidebar Turbo Stream, candidates JSON), `test/integration/api/v2/pulls_test.rb` | ✅ |
| Commits and changed files | `R/pull/:iid` | `listPullRequestCommits`, `listPullRequestFiles` | `test/integration/api/v2/pulls_test.rb` | ✅ |
| Comments and inline diff comments | `R/comments` | `listPullRequestComments`, `createPullRequestComment`, `updatePullRequestComment`, `deletePullRequestComment` | `test/integration/api/v2/pulls_test.rb`, `test/integration/pulls/conflicts_test.rb` (inline position kept) | ✅ |
| Resolve / unresolve diff threads | `R/diff_positions/:id/*` | — | `test/integration/pulls/web_review_merge_test.rb` | ✅ |
| Reviews: approve, request changes, neutral, reset, dismiss | `R/pull/:iid/review/*` | `listPullRequestReviews`, `submitPullRequestReview` | `test/integration/api/v2/pulls_test.rb`, `test/integration/pulls/merge_methods_test.rb`, `test/integration/pulls/web_review_merge_test.rb` (reset / dismiss) | ✅ |
| Merge: merge commit, squash, rebase; approval and code-owner gates (Web only) | `R/pull/:iid/merge` | — | `test/integration/pulls/merge_methods_test.rb`, `test/integration/pulls/web_review_merge_test.rb` (Web endpoint, permission, disabled method), `test/services/repos/code_owners/check_service_test.rb` (the per-PR check lock: skipped while held, TTL, released by its own run only) | ✅ |
| Revert a merged pull request: revert branch and pull request in one step, whatever the merge method; the merge range is recorded write-ahead ([pull_request_revert.md](../design/pull_request_revert.md)) | `R/pull/:iid/revert` | — | `test/integration/pulls/revert_test.rb`, `test/integration/pulls/merge_methods_test.rb` (recorded range, unfinished merges) | ✅ |
| Conflicts: list, load file content, resolve online | `R/pull/:iid` | — | `test/integration/pulls/conflicts_test.rb` (also the `merge_status` moves: `can_be_resolve` → `resolving` → the fresh verdict after the resolution; a failed resolution → `unchecked`) | ✅ |
| Refresh on push, close when the source branch is deleted | — | — | `test/integration/git/http_push_pull_test.rb` | ✅ |

## 8. Repository issues

A personal repository has **Issues** (its own flat `repo_issue` tracker); a
team repository has a **Tickets** tab (`R/tickets`) listing the team tickets
bound to it, whose pages are the team's. The API v2 repository issue
endpoints serve both: a team repository's "issues" are its bound team tickets.

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Issues: list, create, show, update, delete (personal repos; team repos list their bound team tickets) | `R/issues`, `R/tickets` | `listRepoIssues`, `createRepoIssue`, `getRepoIssue`, `updateRepoIssue`, `deleteRepoIssue` | `test/integration/api/v2/repo_issues_test.rb`, `test/integration/api/v2/repo_lifecycle_test.rb`, `test/integration/repos/issues_web_test.rb` (Web pages) | ✅ |
| Issue comments | `R/issues/:id` discussions | `listRepoIssueComments`, `createRepoIssueComment`, `updateRepoIssueComment`, `deleteRepoIssueComment` | `test/integration/api/v2/repo_issues_test.rb`, `test/integration/mail/notification_mails_test.rb` (mentions) | ✅ |
| Assignee and collaborators | `R/issues/:id/assignee`, `…/collaborators` | `updateRepoIssue` | `test/integration/api/v2/repo_issues_test.rb`, `test/integration/repos/issues_web_test.rb` (Web endpoints) | ✅ |
| Issue attachments | issue form | `listIssueAttachments`, `createIssueAttachment`, `getIssueAttachment`, `updateIssueAttachment`, `deleteIssueAttachment` | `test/integration/api/v2/attachments_test.rb` | ✅ |

## 9. Teams

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Create, transfer ownership, delete | `/teams/new`, `T/settings/danger_zone` | — | `test/integration/teams/lifecycle_test.rb` | ✅ |
| Members: invite, change role, remove | `T/members` | — | `test/integration/teams/lifecycle_test.rb` | ✅ |
| Members: block / activate, remark | `T/members/:id/*` | — | `test/integration/teams/administration_test.rb` | ✅ |
| Built-in role permission matrix | — | — | `test/integration/teams/role_matrix_test.rb`, `test/integration/git/http_push_pull_test.rb` | ✅ |
| Custom roles | `T/settings/roles` | — | `test/integration/teams/administration_test.rb` | ✅ |
| General settings: name, path, avatar | `T/settings` | — | `test/integration/teams/administration_test.rb`, `test/integration/teams/role_matrix_test.rb` | ✅ |
| Labels | `T/settings/labels` | `listTeamLabels` | `test/integration/teams/administration_test.rb`, `test/integration/api/v2/tickets_test.rb`, `test/integration/tickets/tree_and_links_test.rb` | ✅ |
| Templates (ticket / PR / KB doc) | `T/settings/templates` | — | `test/integration/teams/administration_test.rb` | ✅ |
| Team webhooks (CRUD, test, deliveries, redeliver) | `T/settings/web_hooks` | — | `test/integration/notifications/webhooks_test.rb`, `test/integration/teams/administration_test.rb` (redeliver) | ✅ |
| Team home, team repositories page | `T/activities`, `T/repos` | — | `test/integration/accounts/public_pages_test.rb` (email shown to signed-in users only) | ✅ |

## 10. Tickets ([ticket_system.md](../design/ticket_system.md))

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Create (full page, form meta, dynamic fields, defaults, parent schedule) | `T/tickets/new` | `createTeamTicket` | `test/integration/team_tickets_create_test.rb`, `test/services/tickets/create_service_test.rb`, `test/integration/api/v2/tickets_test.rb` | ✅ |
| Detail page, breadcrumb, custom fields | `T/tickets/:id` | `getTeamTicket` | `test/integration/team_tickets_show_test.rb`, `test/services/tickets/show_service_test.rb`, `test/integration/api/v2/tickets_test.rb` | ✅ |
| Update (inline edit, assignee, collaborators, field values) | `T/tickets/:id` | `updateTeamTicket` | `test/services/tickets/update_service_test.rb`, `test/integration/team_tickets_show_test.rb`, `test/integration/tickets/tree_and_links_test.rb`, `test/integration/api/v2/tickets_test.rb` | ✅ |
| List, filters, sort | `T/tickets` | `listTeamTickets` | `test/integration/team_tickets_filter_test.rb`, `test/integration/tickets/filters_test.rb`, `test/integration/tickets/config_test.rb`, `test/integration/api/v2/tickets_test.rb` | ✅ |
| Parent / child tree, links, labels | `T/tickets/:id/children` | `listTeamTicketChildren` | `test/integration/tickets/tree_and_links_test.rb`, `test/integration/api/v2/tickets_test.rb` | ✅ |
| Repository binding: one repository at most, the Repository dropdown of the new-ticket form and the ticket page; bound tickets can be linked from the repository's pull requests | `T/tickets/new`, `T/tickets/:id`, `PUT T/tickets/:id/repo` | — (Web only) | `test/integration/pulls/ticket_links_test.rb` (endpoint, binding rules) | ✅ |
| Commit-message commands on push: the `[IDENT] …` prefix link, `link` / `close` / `comment` / `state to <title>` (`state to` goes through `Tickets::UpdateService`: the pusher's permission and the ticket type's own states) | — (on push) | — | `test/jobs/git/process_commit_messages_job_test.rb`, `test/services/tickets/commit_prefix_linker_test.rb` | ✅ |
| Recycle bin: soft delete, recover subtree, hard delete | `T/tickets/:id/recycle_bin`, `…/recover` | `deleteTeamTicket` | `test/integration/tickets/recycle_bin_test.rb`, `test/services/tickets/destroy_service_test.rb`, `test/integration/api/v2/tickets_test.rb` | ✅ |
| Comments / discussions | `T/tickets/:id` discussions | `listTeamTicketComments`, `createTeamTicketComment`, `updateTeamTicketComment`, `deleteTeamTicketComment` | `test/integration/api/v2/tickets_test.rb`, `test/integration/tickets/web_discussions_test.rb` (Web, author-only edit) | ✅ |
| Configuration: types, states, priorities | `T/settings/ticket_type`, `…/ticket_state`, `…/ticket_priority` | `listTeamTicketTypes`, `listTeamTicketStates`, `listTeamTicketPriorities` | `test/integration/tickets/config_test.rb`, `test/services/tickets/create_service_test.rb` (custom type), `test/integration/api/v2/tickets_test.rb`, `test/integration/tickets/settings_pages_test.rb` (Web settings pages) | ✅ |
| Ticket attachments | ticket page | `listTicketAttachments`, `createTicketAttachment`, `getTicketAttachment`, `updateTicketAttachment`, `deleteTicketAttachment` | `test/integration/api/v2/attachments_test.rb` | ✅ |

## 11. Sprints

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| CRUD, start, complete ([lifecycle](../design/sprints.md)) | `T/sprints`, `T/sprints/*` | `listSprints`, `createSprint`, `getSprint`, `updateSprint`, `deleteSprint` | `test/integration/team_sprints_crud_test.rb`, `test/integration/api/v2/sprints_test.rb`, `test/models/sprint_test.rb` | ✅ |
| Backlog planning, move tickets, reopen | `T/sprints/planning`, `T/sprints/move_tickets`, `T/sprints/:id/reopen` | — | `test/integration/sprints/planning_test.rb` | ✅ |
| Ticket–sprint association: backlog scope, sprint-managed due dates ([rules](../design/ticket_system.md#sprint-association)) | sprint switcher + read-only due date on `T/tickets/:id`; planning moves | `createTeamTicket` / `updateTeamTicket` (`sprint_id`), `updateSprint` (`end_date` cascade) | `test/models/ticket_test.rb`, `test/models/sprint_test.rb`, `test/integration/team_sprints_crud_test.rb`, `test/integration/api/v2/tickets_test.rb` | ✅ |

## 12. Knowledge base

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Entry tree, folders, documents | `T/kb`, `T/kb/entries/*`, `T/kb/folders`, `T/kb/spaces` | `listKbEntries`, `createKbFolder`, `updateKbFolder`, `deleteKbFolder` | `test/integration/api/v2/knowledge_bases_test.rb`, `test/integration/knowledge_bases/file_service_test.rb`, `test/integration/knowledge_bases/web_pages_test.rb` (Web tree, folders, documents) | ✅ |
| Documents: show, create, edit, delete | `T/kb/docs/:id` | `getKbDoc`, `createKbDoc`, `updateKbDoc`, `deleteKbDoc` | `test/integration/api/v2/knowledge_bases_test.rb`, `test/integration/knowledge_bases/web_pages_test.rb` (Web pages, drafts, stale-edit conflicts); `test/models/kb_document_test.rb` (PostgreSQL storage, search vector, limits, transactions) | ✅ |
| Move, restore entries | `T/kb/entries/:id/move`, `…/restore` | — | `test/integration/knowledge_bases/entries_web_test.rb` | ✅ |
| Search | `T/kb/search` | `searchKbEntries` | `test/integration/api/v2/knowledge_bases_test.rb` | ✅ |
| Document discussions (flat thread, attachments) | `T/kb/docs/:id` discussions | — | `test/integration/knowledge_bases/discussions_test.rb` | ✅ |
| Document attachments | doc page | `listKbDocAttachments`, `createKbDocAttachment`, `getKbDocAttachment`, `updateKbDocAttachment`, `deleteKbDocAttachment` | `test/integration/api/v2/attachments_test.rb` | ✅ |

## 13. Notifications ([event_bus_design.md](../design/event_bus_design.md))

| Feature | Web | API v2 | Tests | Status |
|---------|-----|--------|-------|--------|
| Event bus fan-out to the inbox | — | — | `test/integration/notifications/inbox_test.rb` | ✅ |
| Email: event templates, threading, actor exclusion, mentions | — | — | `test/integration/mail/notification_mails_test.rb`, `test/mailers/dispatcher/mailer_test.rb` | ✅ |
| Devise account mails (password reset, confirmation, account removal) | — | — | `test/mailers/devise_mailer_test.rb` | ✅ |
| SMTP from system settings, mail switch | — | — | `test/mailers/system_mail_interceptor_test.rb` | ✅ |
| One-click unsubscribe | `/-/unsubscribe/:token` | — | `test/integration/mail/notification_mails_test.rb` (page opens), `test/mailers/dispatcher/mailer_test.rb` (headers) | ✅ |
| Webhook v1 payloads, signing ([webhooks.md](../api/webhooks.md)) | — | — | `test/integration/notifications/webhooks_test.rb`, `test/serializers/webhooks/v1/payload_test.rb` | ✅ |
| IM channels (Feishu / Slack / WeCom / DingTalk) | — | — | — (no settings page yet) | ❌ |
| Delivery / inbox retention cleanup jobs | — | — | `test/jobs/cleanup_jobs_test.rb` | ✅ |

## 14. Git access and internal API

Hook business rules and lifecycle: [git_hooks.md](../git/git_hooks.md).

| Feature | Entry | Tests | Status |
|---------|-------|-------|--------|
| Smart HTTP clone / pull / push (PAT, anonymous public, role matrix, protected branches, non-fast-forward, tags, batch push) | http-gate | `test/integration/git/http_push_pull_test.rb` | ✅ |
| SSH clone / push | ssh-gate | `test/integration/git/ssh_test.rb` | ✅ |
| Git LFS (HTTP + SSH `git-lfs-transfer` push / clone, PATs, passwords, deploy keys, public repos, read-only refusals, unsigned requests to lfsd refused, links keyed by `repos.id`: renames keep them and deleting a repository unlinks them) | http-gate / ssh-gate → lfsd | `test/integration/git/lfs_test.rb` | ✅ |
| Gitaly hooks: allowed, pre / post receive | `/api/v1/internal/allowed`, `…/pre_receive`, `…/post_receive` | `test/integration/api/v1/internal/gitaly_test.rb` | ✅ |
| Raw authorization, blob block check | `/api/v1/internal/authorize/raw`, `…/check-blob-block` | `test/integration/api/v1/internal/git_api_test.rb` | ✅ |
| OAuth token introspection and exchange (MCP) | `/api/v1/internal/oauth/introspect`, `…/oauth/exchange` | `test/integration/api/v1/internal/oauth_test.rb` | ✅ |
| SSH key lookup, route lookup, user validation | `/api/v1/internal/authorized_keys`, `…/discover*`, `…/route/*` | `test/integration/api/v1/internal/ssh_test.rb` (signed and refused requests, path and query bound to the signature; a blocked user's key still resolves on purpose, access is refused by `authorize/access`), `test/integration/git/ssh_test.rb`; deploy keys are managed in the repo settings only (the unreachable `…/repos/:id/keys*` endpoints were removed) | ✅ |
| Subversion access (no gateway calls it yet) | `/api/v1/internal/authorize/subversion`, `…/subversion/route/*` | `test/integration/api/v1/internal/subversion_test.rb`; read-only `dirs` untested | ✅ |
| Post-receive processing (durable receipts, bulk activities/hooks, per-ref effects, recovery, stale-receipt sweep, web writes) | `Git::PostReceiveJob`, `Git::PushTaskJob`, `Git::RecoverPushesJob`, `Git::PushReceiptCleanupJob` | `test/models/git_push_receipt_test.rb` (the receipt's named status moves and scopes), `test/jobs/git/post_receive_job_test.rb`, `test/jobs/cleanup_jobs_test.rb` (ended receipts past retention), `test/integration/git/post_receive_test.rb`, `test/integration/api/v1/internal/gitaly_test.rb` | ✅ |

## 15. API v2 platform and AI agents

| Feature | Entry | Tests | Status |
|---------|-------|-------|--------|
| OpenAPI spec matches routes, scopes and `$ref`s | `docs/api/v2/`, `bin/rails api:docs:check` | `test/integration/api/v2/openapi_spec_test.rb` | ✅ |
| PAT scopes (`write` implies `read`), token format | — | `test/models/oauth_access_token_test.rb`, every API test | ✅ |
| OAuth 2.1: discovery, dynamic client registration, PKCE, consent, refresh rotation, resource binding | `/.well-known/*`, `/oauth/*` | `test/integration/oauth_discovery_test.rb`, `test/integration/oauth_authorization_flow_test.rb`, `test/jobs/oauth/dynamic_client_cleanup_job_test.rb` | ✅ |
| MCP-audience tokens refused by API v2 | API v2 | `test/integration/api/v2/mcp_tokens_test.rb` | ✅ |
| Markdown attachments of a repo | `uploadRepoAttachment`, `deleteRepoAttachment` | `test/integration/api/v2/repos_test.rb` | ✅ |

## 16. Administration

| Feature | Web | Tests | Status |
|---------|-----|-------|--------|
| Admin dashboard, panel permission bits | `/admin` | `test/integration/admin/panels_test.rb` | ✅ |
| System settings (hot reload, secrets, validation, test mail) | `/admin/system_settings` | `test/integration/admin/system_settings_test.rb`, `test/models/system_setting_test.rb` | ✅ |
| User management: create, edit, block, activate, delete | `/admin/users` | `test/integration/admin/panels_test.rb` (role assignment), `test/integration/admin/users_test.rb` | ✅ |
| Sidekiq dashboard | `/admin/sidekiq` | `test/integration/admin/sidekiq_test.rb` | ✅ |
| Repository backups ([repository_ha.md](../git/repository_ha.md)): nightly window in the server's local time, increments of pushed repositories, weekly full backups that prune to one chain, the full-backup day's checksum check, the weekly restore drill, purge with the trash; settings section `repo_backup`, rake `gitaly:backup` / `gitaly:restore`; an admin's manual backup and restore of one repository, refused while another run is queued or running | `/admin/system_settings`, `Git::BackupRepositoriesJob`, `/admin/repos/:id` | `test/services/repo_backups/schedule_test.rb`, `test/services/repo_backups/planner_test.rb`, `test/services/repo_backups/lock_test.rb`, `test/services/repo_backups/slots_test.rb`, `test/services/repo_backups/runner_test.rb`, `test/services/repo_backups/verifier_test.rb`, `test/jobs/git/backup_repository_job_test.rb`, `test/jobs/git/backup_repositories_job_test.rb`, `test/jobs/git/mark_repo_changed_job_test.rb`, `test/jobs/git/trash_cleanup_job_test.rb`, `test/integration/admin/repos_test.rb` (manual run buttons), `test/integration/git/repo_backup_test.rb` (manual backup / restore, push mark, backup / increment / prune / restore cycle against the integration gitaly's file sink); gitaly side: `prune_repository_backups_test.go`, `backup_chain_test.go`, MinIO with `GITALY_TEST_S3_URL` | ⚠️ the cycle is exercised against a `file://` sink; the S3 sink (MinIO) is covered by the gitaly Go tests only |
| Repository management: list / filter, archive, visibility, transfer (changes the owner), delete; panel bit `repositories`, typed-name confirmation for transfer and delete, danger operation log | `/admin/repos` | `test/integration/admin/repos_test.rb` | ✅ |
| Team management: list, open a team's settings, transfer its ownership (the former owner becomes manager), change its avatar; panel bit `teams`, which also carries the owner's access to team repositories only | `/admin/teams` | `test/integration/admin/teams_test.rb` | ✅ |

## 17. Platform

| Feature | Entry | Tests | Status |
|---------|-------|-------|--------|
| Markdown / editor preview, upload staging, Markdown assets, Web attachments | `/preview/*`, `/uploads/stage`, `/markdown_assets`, `/attachments` | `test/integration/markdown_uploads_test.rb` | ✅ |
| Outbound URL blocking (SSRF) | `Gitskiff::UrlBlocker` | `test/lib/gitskiff/url_blocker_test.rb` | ✅ |
| Reserved namespace / repository paths and git ref names | `Gitskiff::PathRules`, `GitObject::RefValidator` | `test/lib/gitskiff/path_rules_test.rb` | ✅ |
| Stable `db/schema.rb` dump whatever way the database was built | `bin/rails db:schema:dump` | `test/lib/gitskiff/schema_canonicalizer_test.rb` | ✅ |
| Upload / orphan file cleanup jobs | `Files::*Job` | `test/jobs/cleanup_jobs_test.rb` | ✅ |
| Color themes: each declares its tone and ramp, text contrast | avatar menu → Theme (`PATCH /theme`) | `test/lib/theme_tokens_test.rb` | ✅ |
| Test execution plan | `test/integration_plan.rb` | `test/integration_plan_test.rb` | ✅ |
| Demo recording data: `demo:create_pull_requests` (twenty PRs from the `target-NN` / `source-NN` branches, two reviewers who may review and never the author, a second label; [lib/tasks/demo/README.md](../../lib/tasks/demo/README.md)) | `bin/rails demo:create_pull_requests` | `test/lib/seeder/demo_pull_requests_test.rb` | ✅ |

## 18. Go services

These have their own `go test` suites and are not run by `bin/test`
(which exercises them end to end through the Git and LFS tests above).

| Project | Role | Go test files |
|---------|------|---------------|
| `golang/git-gate` | HTTP / SSH gateways | 8 |
| `golang/git-lfs` | lfsd | 11 |
| `golang/mcp` | MCP server ([mcp_server.md](../api/mcp_server.md)) | 5 |
| `golang/auth` | shared request signing | 1 |
| `golang/git-hook` | Gitaly hooks | 7 |
| `golang/gitaly` | vendored Gitaly (upstream tests) | 491 |

---

## 19. CI/CD ([cicd_design.md](../design/cicd_design.md))

| Feature | Web / machine API v1 | API v2 | Tests | Status |
| --- | --- | --- | --- | --- |
| Team integrations, repository jobs, run pages, delivery log and send test | `T/settings/cicd`, `R/settings/cicd`, `R/cicd` | — | `test/services/cicd/configuration_test.rb`, `test/controllers/cicd_controller_test.rb`, `test/models/cicd/schema_test.rb`, `test/models/cicd_models_test.rb`, `test/integration/cicd/pages_test.rb` | ✅ |
| Event-driven triggers, signed dispatch, retries and idempotent reruns | PR checks rerun; EventBus listener | — | `test/integration/cicd/trigger_test.rb` | ✅ |
| Per-run callbacks and state transitions | `POST /api/v1/hooks/cicd/runs/:id` | — | `test/integration/api/v1/hooks/cicd_runs_test.rb` | ✅ |
| Required checks and merge enforcement | PR merge box, branch protection settings | — | `test/integration/cicd/merge_gate_test.rb` | ✅ |
| Local Jenkins seed and live browser updates | Optional Jenkins stack, PR checks frames | — | `test/integration/cicd/ci_seed_test.rb`, `test/integration/cicd/pages_test.rb` | ⚠️ Seed and rendered frames tested; real Jenkins execution and multi-user live browser acceptance remain manual ([checklist](../operations/jenkins_ci.md#gitskiff-checks)) |

---

## TODO

### Test gaps (by priority)

Most feature rows cover the main path and key permission cases. CI/CD runtime acceptance is marked ⚠️ above; the following secondary cases remain untested.

1. **Web pages, leftovers**: truly stale branches and the my-branches count.
2. **Background jobs**: repo stats; contribution statistics.
3. **Internal API**: the `discover_key` old / new lookup mismatch log.
4. Blocked by the feature gaps below: avatar removal, Web commits filtered by path, the `replacing_primary` entry point, enforcement of bypassers / strict status checks / code owner review.

### Feature gaps

- IM notification channels: settings page, request signing, rich formats (see [event_bus_design.md](../design/event_bus_design.md)).
- Branch protection settings that are stored but never enforced: `bypasser` members, `strict_status_checks` / legacy `required_status_check_contexts`, `require_code_owner_review` (code owners follow the global `Setting.access_codeowner?` switch instead).
- The Web commits page (`CommitsController#index`) ignores `path`, although `Repos::Commits::ListService` supports it (API v2 uses it).
- Avatar: there is no Web action to remove an avatar, and upload errors (too large / invalid type) flash a missing-translation message instead of the existing `profiles.show.avatar_*` strings.
- The `replacing_primary` email state has no entry point: `create_email` always creates `pending` emails, so only `Email#confirm!`'s handling of that state is reachable.
- Product decisions still open (found while writing tests, unchanged):
  - deleting a user deletes their personal namespace with its repos, including other users' PRs in those repos;
  - a team member may edit other users' repo issues on the Web (team role grants update) but not delete them, while the API allows writes by the author only.
- MCP server: production deployment and verification with real clients.
- Line coverage (`bin/test --coverage`) is deferred: this document tracks coverage per feature instead. Revisit if the gaps above shrink and branch-level gaps start to matter.

Reviewed and kept as intended:

- `R/raw/:blob_id` reads by blob id: blob ids are content-addressed, repo read access is checked first, and `path` only names the download, so a wrong path still returns the blob.
- GPG signatures count only confirmed emails: an imported email without `confirmed_at` is the user's own unconfirmed primary email, and an unproven address must not mark commits as verified.
