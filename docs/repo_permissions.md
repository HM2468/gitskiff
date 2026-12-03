# Repo Permissions & Roles

Repository access is a five-tier integer `access_level` (model `RepoMember`,
table `repo_members`). It is the single measurement unit for repository
permissions across the whole system: team roles, direct repository members and
Branch Protection tiers all resolve to it. The rules come first; everything
under "Implementation" describes how the code applies them.

## Repository roles

The five repository roles are **Repo Viewer** (10), **Repo Developer** (20),
**Repo Maintainer** (30), **Repo Admin** (40) and **Repo Owner** (50). Below
they are called Viewer, Developer, Maintainer, Admin and Owner. Every role
includes everything the roles below it allow. The lowest level's enum key and
API value stay `reader` (`RepoMember::READER`).

| Role | access_level | Rules |
|------|-------------|-------|
| Repo Owner | 50 | Everything of Repo Admin. Delete, clear, transfer and archive the repository. Grant Repo Admin to other members. |
| Repo Admin | 40 | Everything of Repo Maintainer. Every repository settings page — general settings, features, members and roles, webhooks, deploy keys, LFS files, push rules, branch protection, read-only files — summarised as *repository settings*. Push to the default branch when no branch protection rule restricts it. Cannot grant Repo Admin or Repo Owner. |
| Repo Maintainer | 30 | Everything of Repo Developer. Edit, update and delete all content of the repository: wiki pages, tickets, pull requests, tags, releases and the like. A pull request is closed, never deleted; a ticket linked to the repository is only unlinked from it, never deleted from here. |
| Repo Developer | 20 | Everything of Repo Viewer. Push code, branches and tags; create wiki pages, tickets, pull requests, tags and releases; edit and delete the ones they created themselves (same exceptions: a pull request is closed, a linked ticket is unlinked). Comment on and review pull requests. |
| Repo Viewer | 10 | Open the repository pages and browse; clone and pull; read every repository resource: wiki pages, tickets, pull requests, tags, releases, comments. |

### A team role holds one repository role

A team role grants repository access **as one of the five roles, as a
whole**: it picks a level that applies to every repository of the team, never
single actions — repository permissions are handed to the repository role in
one package and are not refined inside the team role. The team role page
names and describes the five levels exactly like the repository roles page
(both read `repos.settings.members.access_levels.*` and
`repos.settings.roles.levels.*`); the fine-grained rules live with the
repository role. Checking a higher level on the team role page checks every
lower level with it.

### Members and team roles

- **A direct grant only raises a team member's level, never lowers it.** On
  the members page a team member can be granted any role above the one the
  team role already gives them — a team Contractor can be made Repo Developer,
  a team Owner cannot be made Repo Maintainer. To restrict a team member,
  change the team role.
- **A team member who holds both a team role and a repository membership acts
  by the higher level** (`max`), so the two never conflict.
- A team role without a repository level derives 0. The builtin contractor is
  such a role: no repository member, and an explicit `repo_members` grant is
  the only way to give it one repository's access.
- An Owner grants up to Repo Admin, an Admin up to Repo Maintainer; Owner
  records themselves follow "Owner records".
- A member locked by the team gets nothing, grant or not.

## Implementation

### Team repositories

Team members act through their team role's level. Anyone with an explicit
`repo_members` grant — an outside collaborator who is not in the team, or a
member granted more than their role gives — also acts by the granted
repository role (`RepoPolicy#team_gate!`). Creating a public team repository
needs the team owner (`RepoPolicy#open_source!`).

Personal-repository issues follow these levels (`RepoConcerns::Issue`),
with one exception: the issue's author may delete it while they can still read the
repo. Authorship grants no edit rights and participation none at all, and a
public repo lets everyone read and comment but not open issues. Comment
authors may still delete their own comments. Team tickets bound to a team
repository follow the team (`TeamPolicy`); the repository only adds readers
(whoever may read its issues may read them).

The contractor derives level 0 — the private repository, its pull requests and
its wiki are hidden like from a stranger (`RepoPolicy#read_wiki!` needs the
repository itself; the team's wiki read bit alone opens no wiki of a private
repo), the team's tickets bound to it stay readable, a public repository
reads like anyone's, and an explicit `repo_members` grant applies as to any
other member.

Threshold mapping in `User` (app/models/user.rb):

```
can_read_repo?   >= 10 (READER)      — public repos short-circuit to true
can_write_repo?  >= 20 (DEVELOPER)
can_merge_repo?  >= 30 (MAINTAINER)
can_admin_repo?  >= 40 (ADMIN)
owns_repo?       >= 50 (OWNER)
```

### Pull request actions

Every pull request action follows the access level alone
(`RepoConcerns::PullRequest` → `PullRequestPolicy`). The team role has no
pull request bits — `TeamPolicy` is not consulted, so the role's repository
level is the only team input.

| Action | Who |
|---|---|
| Read a pull request, comment on it | whoever may read the repository (`read_repo!`); a public repository takes it from anyone |
| Open a pull request | Developer (20); any signed-in user on a public repository |
| Merge into a non-protected branch | Developer (20) — no team merge bit |
| Merge into a protected branch | the branch protection policy decides (`PullRequestPolicy#merge!`); a read-only branch never |
| Edit (title, description, labels, reviewers — open pull requests only), close / reopen / toggle draft | Maintainer (30), or the author while they can still read the repository |

Who that is on a private team repository (pinned by `test/policies/repo_policy_test.rb`;
until the ladder lands a custom role's level comes from its repo bits, see
"Repository permissions of a team role today"):

| Who | Level | Read | Open | Edit / close others' | Merge (unprotected) |
|---|---|---|---|---|---|
| team owner (builtin, owns the namespace) | 50 | ✓ | ✓ | ✓ | ✓ |
| manager (builtin) | 40 | ✓ | ✓ | ✓ | ✓ |
| maintainer (builtin) | 30 | ✓ | ✓ | ✓ | ✓ |
| developer (builtin) | 20 | ✓ | ✓ | — | ✓ |
| member (builtin) | 10 | ✓ | — | — | — |
| contractor (builtin) | 0 | — | — | — | — |
| contractor with an explicit Developer grant | 20 | ✓ | ✓ | — | ✓ |
| custom role at Viewer level (repo read only) | 10 | ✓ | — | — | — |
| custom role at Maintainer level | 30 | ✓ | ✓ | ✓ | ✓ |
| custom role without a repository level | 0 | — | — | — | — |

On a public repository anyone signed in may read, comment and open pull
requests; the other actions still follow the level.

### Why the team role has no pull request bits

Until 2026-12-02 (`a3f78b3f`) pull requests were a `TeamRole` resource of
their own — five local + five global bits in `permissions_1[10–19]`, now
reserved. Reading and opening a pull request asked the team bit first and
fell back to an explicit `repo_members` grant only when the bit was denied,
while editing, closing and merging already followed the access level, so the
role page offered checkboxes that were never read. Before → after, on a
private team repository (read / open / edit / merge / close):

| Who | Level | Before | After |
|---|---|---|---|
| manager | 40 | ✓ / ✓ / ✓ / ✓ / ✓ | unchanged |
| developer | 20 | ✓ / ✓ / — / ✓ / — (the role page's edit / merge boxes had no effect) | unchanged — the dead boxes are gone |
| member | 10 | ✓ / **✓** / — / — / — (a read-only role that could open pull requests) | ✓ / **—** / — / — / — |
| contractor with an explicit Developer grant | 20 | ✓ / ✓ / — / ✓ / — (through the grant fallback) | unchanged (now derived from the level) |
| custom role: repo read, no pull request bit | 10 | **—** / — / — / — / — (could read the repo, 403 on its pull requests) | **✓** / — / — / — / — |
| custom role: pull request read bit only, no repo read | 0 | **✓** / — / — / — / — (could read the pull requests of a repo it could not read) | **—** / — / — / — / — (level 0, the bit is ignored) |
| custom role: no pull request bit, global maintain | 30 | **—** / **—** / ✓ / ✓ / ✓ | ✓ / ✓ / ✓ / ✓ / ✓ |

Behavior changes that came with the switch:

1. Member (Viewer) can no longer open pull requests on private team
   repositories; public repositories are unchanged.
2. A custom role cannot switch pull request reading / opening off on its
   own: reading pull requests goes with reading the repo, opening them with
   Developer.
3. A role with only the pull request read bit used to read the pull
   requests of a repository it could not read — closed.
4. The Developer role page loses checkboxes that never took effect — no
   behavior change.

Existing role rows keep the old bits set until the role is saved again
(`permissions_from_actions` rebuilds both masks from zero, and posted
checkboxes of a removed resource are ignored); nothing reads them. Reusing
bits 10–19 for a new resource needs a data migration that zeroes them first.

### Effective level resolution

`User#repo_access_level(repo)` — the single entry point, memoized per request:

```
effective_level = max(
  team_level,           # the team role's repository level (0 for non-members / personal repos)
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

### The danger zone

The settings pages (general, features, members, roles, webhooks, deploy keys,
LFS files, push rules, branch protection, read-only files, danger zone) open
for the `setting` gate — Admin level or the team's setting bit. Under the
rules above every settings page follows Repo Admin; delete, clear, transfer
and archive are Repo Owner actions.

| Operation | Gate today |
|---|---|
| Change visibility, archive / unarchive | `setting` only (`RepoSettingsController` `authorize_admin_repo!`) |
| Transfer to another namespace | the delete gate on the repository plus `create_repo` on the target namespace |
| Delete | `RepoPolicy#destroy!`: team repositories ask the team's destroy bit and then `repo_admin? \|\| repo_creator?`; personal repositories `repo_admin?` only. An explicit Admin or Owner grant does not unlock deletion of a team repository. |

There is no "clear the repository" operation; `clear!` is a name without a
policy method or route.

### Repository permissions of a team role today

Until the ladder lands, a team role carries per-action repository bits and
its level is derived from them; the paragraphs below describe that
derivation. The ladder replaces the bits: the role stores its level directly
(`TeamRole#repo_access_level`), the repository checkboxes of the role page
become the five-level ladder, and the bits below are retired.

`TeamRole#repo_access_level` derives the level from permission bits
dynamically, so custom roles work too. ADMIN and MAINTAINER require the
GLOBAL bits — local bits mean "related to me" and must not grant team-wide
power:

| Condition (permission bits) | Derived level |
|---|---|
| `global_setting_repo?` | Admin (40) |
| `global_maintain_repo?` | Maintainer (30) |
| `push_repo?` or `global_push_repo?` | Developer (20) |
| `read_repo?` or `global_read_repo?` | Viewer (10) |
| none of the above | 0 (no access) |

The team role repo bits (`TeamRoleRule`, `permissions_2[0–31]`, 16 local +
16 global) are ordered along the same ladder: `read` (view + clone/pull —
there is no separate pull bit), `push`, `maintain`, `setting`, `destroy`, plus
`create` (create repos in the team). Each has a local ("related to me") and a
global ("all team repos") variant. `maintain` is named after the level its
global bit derives (Maintainer, 30: merging into / pushing protected branches
and editing anyone's pull request); it was called `merge_pr` until 2026-12-02.

Repo settings sub-pages carry their own bits so they can be granted without
full repo `setting`: `webhook` (web hooks), `deploy_key` (deploy keys) and
`lfs` (LFS files). `RepoPolicy#webhook!` / `#deploy_key!` / `#lfs!` check
them the same way `#setting!` checks `setting` (global bit, or local bit +
repo admin or owner — access level ≥ 40). The repo header shows the settings entry when any of the
four is granted, and the settings sidebar lists only the permitted pages.
Local bits 9–15 and global bits 25–31 are reserved for future repo settings.
The local `setting` bit has one reader below Admin: `RepoPolicy#release_update!`
asks `setting_repo!` with a Developer block, so on a private team repository
release management needs the local `setting` bit besides Developer (20) — the
developer and maintainer roles carry it.

Resulting mapping for the builtin team roles:

| Team role | Derived repo level | Rationale |
|-----------|-------------------|-----------|
| owner / manager | Admin (40) | Team leads must be able to manage every team repo (settings, members, branch protection) |
| maintainer | Maintainer (30) | The developer's repository bits plus the global maintain bit — the repository Maintainer role (see "Repository roles") on every team repo; no other settings, members or team management |
| developer | Developer (20) | Push only — pushing / merging into protected branches and editing others' pull requests need the maintainer role or an explicit repo_members promotion to Maintainer (merging into a non-protected branch needs Developer, see "Pull request actions") |
| member | Viewer (10) | Read-only access |
| contractor | none (0) | Not a repository member: documents and tickets only; an explicit `repo_members` grant is the only way to give one repository access |

Until the ladder lands, Owner (50) is never derived from a team role —
ownership always requires an explicit `repo_members` record.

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
