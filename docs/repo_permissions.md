# Repo Permissions & Roles

Repo-level access is a five-tier integer `access_level` (model: `RepoMember`,
table: `repo_members`). It is the single measurement unit for repository
permissions across the whole system: team roles, direct repo members, and
Branch Protection policy tiers all resolve to it.

## Access levels

| Role | access_level | Capabilities |
|------|-------------|--------------|
| Reader | 10 | clone/pull, browse code, read issues/PRs, comment |
| Developer | 20 | + push non-protected branches, create branches/tags, open PRs, merge PRs into non-protected branches, create and edit issues |
| Maintainer | 30 | + edit and close others' PRs, push / merge into protected branches (subject to policy), manage branch protection |
| Admin | 40 | + repo settings, manage members (grant up to Admin), change visibility, delete issues |
| Owner | 50 | + transfer/delete repo, grant/revoke Owner |

Pull requests: merging into a non-protected branch needs write access
only — no team merge bit. Protected branches are decided by their branch
protection policy. A PR's author may always edit and close their own PR.
Every pull request action follows the access level alone
(`RepoConcerns::PullRequest`): reading goes with reading the repo, opening
needs Developer, editing / closing someone else's PR needs Maintainer. The
team role has no pull request bits — `TeamPolicy` is not consulted, so the
role's repo bits (through `repo_access_level`) are the only team input.

On team repos, team members answer through their team role first. Anyone
with an explicit `repo_members` grant — an outside collaborator who is not
in the team, or a member granted more than their role maps to — also acts by
the granted repo role (`RepoPolicy#team_gate!`). Team-wide powers stay with
the team: deleting a team repo needs the team's destroy bit, and visibility
changes need the namespace owner, whatever the grant. A member locked by the
team gets nothing, grant or not.

Personal-repository issues follow these levels (`RepoConcerns::Issue`),
with one exception: the issue's author may delete it while they can still read the
repo. Authorship grants no edit rights and participation none at all, and a
public repo lets everyone read and comment but not open issues. Comment
authors may still delete their own comments. Team tickets bound to a team
repository follow the team (`TeamPolicy`); the repository only adds readers
(whoever may read its issues may read them).

Threshold mapping in `User` (app/models/user.rb):

```
can_read_repo?   >= 10 (READER)      — public repos short-circuit to true
can_write_repo?  >= 20 (DEVELOPER)
can_merge_repo?  >= 30 (MAINTAINER)
can_admin_repo?  >= 40 (ADMIN)
owns_repo?       >= 50 (OWNER)
```

## Effective level resolution

`User#repo_access_level(repo)` — the single entry point, memoized per request:

```
effective_level = max(
  team_derived_level,   # TeamRole#repo_access_level (0 for non-members / personal repos)
  repo_member_level,    # repo_members row, else 0
  visibility_floor      # READER(10) for public repos, else 0
)
# Platform admins resolve to OWNER(50).
# Transitional fallback: repo.owner == user also resolves to 50
# (remove after the owner backfill has proven stable).
```

Direct `repo_members` records can only RAISE the level derived from team
roles, never lower it (max semantics). To restrict a team member, adjust the
team role itself.

## TeamRole → access level mapping

`TeamRole#repo_access_level` derives the level from permission bits
dynamically, so custom roles work too. ADMIN and MAINTAINER require the
GLOBAL bits — local bits mean "related to me" and must not grant team-wide
power:

| Condition (permission bits) | Derived level |
|---|---|
| `global_setting_repo?` | Admin (40) |
| `global_merge_pr_repo?` | Maintainer (30) |
| `push_repo?` or `global_push_repo?` | Developer (20) |
| `read_repo?` or `global_read_repo?` | Reader (10) |
| none of the above | 0 (no access) |

The team role repo bits (`TeamRoleRule`, `permissions_2[0–31]`, 16 local +
16 global) are ordered along the same ladder: `read` (view + clone/pull —
there is no separate pull bit), `push`, `merge_pr`, `setting`, `destroy`, plus
`create` (create repos in the team). Each has a local ("related to me") and a
global ("all team repos") variant.

Repo settings sub-pages carry their own bits so they can be granted without
full repo `setting`: `webhook` (web hooks), `deploy_key` (deploy keys) and
`lfs` (LFS files). `RepoPolicy#webhook!` / `#deploy_key!` / `#lfs!` check
them the same way `#setting!` checks `setting` (global bit, or local bit +
repo maintainer/admin). The repo header shows the settings entry when any of
the four is granted, and the settings sidebar lists only the permitted pages.
Local bits 9–15 and global bits 25–31 are reserved for future repo settings.

Resulting mapping for the builtin team roles:

| Team role | Derived repo level | Rationale |
|-----------|-------------------|-----------|
| owner / manager | Admin (40) | Team leads must be able to manage every team repo (settings, members, branch protection) |
| developer | Developer (20) | Only the local merge bit — merging PRs / pushing protected branches on a specific repo requires an explicit repo_members promotion to Maintainer |
| member / contractor | Reader (10) | Read-only access |

Owner (50) can NEVER be derived from a team role — ownership always requires
an explicit `repo_members` record.

## Owner records

- Repo creation (`Repo#after_create`, same transaction as the INSERT) builds
  an Owner membership for the creator — a repo never exists without an owner.
- The last Owner record of a repo cannot be deleted or demoted.
- Granting/revoking Owner requires an existing Owner (`RepoMemberPolicy`).

## Branch Protection tiers

`BranchProtectionPolicy#push_permission` / `#merge_permission` enum values map
to level thresholds (`PERMISSION_LEVEL_THRESHOLDS`):

| Enum value | Meaning |
|-----------|---------|
| `no_one` | nobody (push only) |
| `owner` | effective_level >= 50 |
| `admins` | effective_level >= 40 |
| `maintainers` | effective_level >= 30 |
| `developers` | effective_level >= 20 |
| `selected_users` | explicit per-user rows in `branch_protection_policy_members` |
