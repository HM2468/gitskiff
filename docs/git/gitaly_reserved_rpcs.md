# Reserved Gitaly RPCs

22 RPCs of the Gitaly fork that no Gitskiff feature reaches today. They are
**kept on purpose** for later features (statistics in particular): do not
remove them, their proto definitions or their Ruby wrappers as dead code.

The list comes from a static reachability audit (2026-12-27): callers outside
`lib/gitaly/client/`, `lib/git_object/` and `app/git/`, plus the Go services.
Dynamic calls can escape it. When a feature starts using one of these, remove
its row here.

"Client" is the method in `lib/gitaly/client/`; "none" means the Go handler has
no Ruby wrapper yet. None of these paths is exercised by the product, so check
behavior and tests before building on one.

## Statistics, search and inspection

| RPC | Client | What it does |
|---|---|---|
| `CommitStats` | `CommitService#commit_stats` | Added and deleted line counts of a commit |
| `CommitsByMessage` | `CommitService#commits_by_message` | Commits whose message matches a query |
| `ListCommitsByRefName` | `CommitService#list_commits_by_ref_name` | The commit of each given ref |
| `FindChangedPaths` | `CommitService#find_changed_paths` | Changed files of commits with their status |
| `GetRawChanges` | `RepositoryService#raw_changes_between` | Raw change metadata between two revisions |
| `ListTagNamesContainingCommit` | `RefService#tag_names_contains_sha` | Tags that contain a commit |
| `SearchFilesByName` | `RepositoryService#search_files_by_name`, `#search_files_by_regexp` | Files matched by name |
| `DiskStatistics` | `ServerService#disk_statistics` | Disk space of the storages |

## Writes on behalf of a user

| RPC | Client | What it does |
|---|---|---|
| `UserCherryPick` | `OperationService#user_cherry_pick` | Cherry-picks a commit onto a branch |
| `UserUpdateBranch` | `OperationService#user_update_branch` | Moves a branch to a revision, running the hooks |
| `UserApplyPatch` | `OperationService#user_commit_patches` | Applies patches to a branch |
| `UserRewriteCommit` | `OperationService#user_rewrite_commit` | Rewrites a commit's message, or re-creates it without parents (`REINIT`) |
| `UserRebaseRemote` | `OperationService#rebase_remote` | Rebases a branch onto one of another repository |

Before using `UserRewriteCommit`: its handler moves the ref directly, so no
hook (branch protection included) runs, and it writes a hardcoded committer.
Fix both first.

`UserCherryPick` shares `call_cherry_pick_or_revert` and
`handle_cherry_pick_or_revert_response` with `UserRevert`
([pull_request_revert.md](../design/pull_request_revert.md)).

## Remotes and repository administration

| RPC | Client | What it does |
|---|---|---|
| `FindAllRemoteBranches` | `RefService#remote_branches` | Branches under `refs/remotes/` |
| `FindRemoteRepository` | none | Whether a URL points to a Git repository |
| `FindRemoteRootRef` | none | Default branch of a remote |
| `UpdateRemoteMirror` | none | Pushes ref differences to a mirror |
| `FetchRemote` | none | Fetches refs from a remote URL |
| `CreateRepositoryFromURL` | none | Creates a repository from a remote URL (also used by Gitaly's test helpers) |
| `Fsck` | `RepositoryService#fsck` | `git fsck` of a repository |
| `OptimizeRepository` | `RepositoryService#optimize_repository` | On-demand housekeeping; daily maintenance calls the implementation directly, not this RPC |
| `SetFullPath` | `RepositoryService#set_full_path` | Writes `gitlab.fullpath` into the repository's git config |

The remote RPCs take a URL the server connects to. A feature that exposes one
needs its own URL validation (`lib/gitskiff/url_blocker.rb`); repository import
was removed on purpose, so bringing it back is a product decision.
