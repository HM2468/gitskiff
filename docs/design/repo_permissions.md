# Repo Permissions & Roles

> The user-facing rules of this document are also the user manual's `repo_roles`, `team_roles`, `branch_protection` pages (`/manual/<page>`, text in `config/locales/manuals.*.yml`). A rule change updates both.

Repository access is a six-tier integer `access_level` (model `RepoMember`,
table `repo_members`). It is the single measurement unit for repository
permissions across the whole system: team roles, direct repository members and
Branch Protection tiers all resolve to it. The rules come first; everything
under "Implementation" describes how the code applies them.

## Repository roles

The six tiers are **No access** (0, no role at all), **Repo Viewer** (10), **Repo
Developer** (20), **Repo Maintainer** (30), **Repo Admin** (40) and **Repo
Owner** (50) (`RepoMember.access_levels`). Below the five roles are called
Viewer, Developer, Maintainer, Admin and Owner. Every role includes everything
the roles below it allow. The enum keys and API values are `none`,
`reader` (the Viewer's, kept from before), `developer`, `maintainer`, `admin`
and `owner`.

| Role | access_level | Rules |
|------|-------------|-------|
| Repo Owner | 50 | Everything of Repo Admin. Delete, clear and transfer the repository. Grant any repository role to other members, Owner records included. |
| Repo Admin | 40 | Everything of Repo Maintainer. Every repository settings page — general settings, features, members and roles, webhooks, deploy keys, push rules, branch protection, read-only files, danger zone — summarised as *repository settings*. Archive / unarchive the repository, change its visibility and run its garbage collection; create a public repository in a team. Grant repository members up to Repo Maintainer — never Repo Admin or Repo Owner. |
| Repo Maintainer | 30 | Everything of Repo Developer. Edit, update and delete all content of the repository: tickets, pull requests, comments, tags, releases and the like. Link a team ticket to the repository or unlink it from it. Dismiss somebody else's review verdict. A pull request is closed, never deleted. |
| Repo Developer | 20 | Everything of Repo Viewer. Push code, branches and tags — the default branch included; branch protection rules are the only constraint. Create tickets, pull requests, tags and releases; edit and delete the ones they created themselves (same exception: a pull request is closed). Comment on and review pull requests; merge into an unprotected branch. Linking or unlinking a team ticket is the Maintainer's. |
| Repo Viewer | 10 | Open the repository pages and browse; clone and pull; read every repository resource: tickets, pull requests, tags, releases, LFS files, comments — and comment on them. |
| No access | 0 | No repository access: not a repository member. A private repository, its pull requests and the tickets bound to it are hidden; a public repository reads like anyone's. Never stored as a `repo_members` record (`RepoMember#must_grant_access`) — a member is removed instead; the builtin team role contractor holds it. |

### A team role holds one repository role

A team role grants repository access **as one of the six tiers, as a
whole**: it picks a tier that applies to every repository of the team, never
single actions — repository permissions are handed to the repository role in
one package and are not refined inside the team role. The team role page
names the six tiers exactly like the repository roles page (both read
`repos.settings.members.access_levels.*`); the fine-grained rules live with
the repository role and are shown as a permission matrix on the repository
roles page of the user manual (`/manual/repo_roles`,
`RepoRoleMatrix`, `manuals.repo_roles.matrix.*`; the members page links to
it through `settings/members/roles`, which passes the repository's kind and
the viewer's role to highlight). The role
form picks the tier from a dropdown of the six levels — posted as
`team_role[repo_access_level]` and validated against
`TeamRole::REPO_LEVELS`; a new role starts at No access.

The builtin team roles hold these repository roles:

| Team role | Repository role |
|-----------|-----------------|
| owner | Owner (50) |
| manager | Admin (40) |
| maintainer | Maintainer (30) |
| developer | Developer (20) |
| member | Viewer (10) |
| contractor | No access (0) — not a repository member |

A custom role may pick any of the six tiers. The tickets bound to a team
repository follow the level like every other resource (`RepoConcerns::Issue`);
a team ticket without a repository follows the team role's ticket bits
(`TeamPolicy`, docs/design/ticket_system.md) — the contractor, holding no
repository role, still reads and files those.

### Team member and repository member at once: the higher level wins

A user who is both a team member and a repository member acts by **the
higher of the two levels** — the repository role of their team role and the
role of their `repo_members` record never conflict, and nothing ever takes
the lower one. That is what makes raising a team member possible: a team
role hands out one repository role for *every* repository of the team, so
to give a member more on *one* repository, add them on that repository's
members page with a higher repository role. Adding them again with a higher
role raises them in place (`Repos::SettingsController#create_member`): a team
Contractor can be made Repo Developer of one repository, a team Developer
Repo Maintainer of another, and from then on they act by that level there
and by the team role everywhere else.

The rule is one function, `User#repo_access_level(repo)` — the maximum of
the team role's level, the `repo_members` record and the public-visibility
floor — and every check reads it, never the team role or the record alone:

- every repository gate (`RepoPolicy#access_at_least?`) and the pull
  request, ticket and comment gates built on it;
- the team scopes: `TeamPolicy::Scope#resolve_repo_ids` (every team
  repository at Repo Viewer and above; otherwise the public ones plus the
  granted ones), `resolve_repos`, `resolve_pull_requests` and
  `resolve_tickets` (the tickets bound to the readable repositories, plus
  the unbound ones with the ticket read bit);
- the activity feed (`Activities::ObjectScope`) and ticket attachments.

What the record cannot do:

- **Lower a team member.** A record at or below the team role's level is
  rejected (`RepoMember#must_raise_team_derived_level`) and never offered
  on the members page (`Repos::SettingsController#member_candidates`). To
  restrict a team member, change the team role. A grant the team role
  catches up with later (the role raised to its level or above) stays,
  without effect: the members page marks it *Covered by team role* and
  offers only its removal; it takes effect again if the role is lowered.
- **Raise a team-level action.** Creating a repository in the team, a
  public one, the team settings and the like stay with the team role — a
  record is about its repository only.
- **Unlock a locked member.** A member locked by the team is a stranger to
  its repositories, grant or not: nothing on a private one, and on a public
  one only what every signed-in user gets (Repo Viewer).

An Admin grants repository members up to Repo Maintainer, an Owner any
level (`RepoMemberPolicy#within_grant_ceiling?`); the ceiling holds both
ways — an Admin changes or removes only records below Admin, an Admin
record is the Owner's (or its holder's own, `#manages_stored_level?`); Owner records themselves
follow "Owner records". A team role without a repository level derives 0 —
the builtin contractor: no repository member, and an explicit record is the
only way to give it one repository's access.

### Public repositories and anonymous Git access

`repos.visibility` is `private` or `public`. **No page opens without signing
in** (`ApplicationController` runs Devise's `authenticate_user!` for every
controller but Devise's own pages; only the unsubscribe-token page, the
error pages and image downloads skip it). A public repository is public to
the instance's **signed-in** users: every one of them is at least Repo
Viewer on it (the visibility floor) — reads every resource, comments and
opens pull requests — without being a team or repository member. On a team
repository that is inner source: the whole company reads and contributes to
it.

Git clients **without credentials** — anonymous HTTP clone / pull, deploy
keys, the raw-file service — pull a public repository only while the
`anonymous_git_access` system setting is on (`/admin/system_settings`,
`SystemSetting.enabled?(:anonymous_git_access)`); it serves CI, build
scripts and Go modules that carry no token. Its default comes from
`settings.yml` (`anonymous_git_access_enabled`, `GITSKIFF_ANONYMOUS_GIT_ACCESS`):
on for development, tests and the demo, off in the customer deployment
template (`docker/config.example.yml`).

The one predicate is `Repo#public_to?(user)` (user nil = no credentials);
every read path that opens a public repository without a level asks it,
never `visibility_public?` alone: `RepoPolicy#read!` (and the ticket and pull
request reads built on it), `GitApi::AccessService` (anonymous and
deploy-key pulls), the raw service's `is_public` (public `Cache-Control`,
the raw-domain redirect) and `PullRequest.linkable_tickets_for`.

## Implementation

### Team repositories

Team members act through their team role's level
(`team_roles.repo_access_level`, `User#repo_access_level`). Anyone with an
explicit `repo_members` grant — an outside collaborator who is not in the
team, or a member granted more than their role gives — acts by the granted
repository role; a user holding both acts by the higher of the two (see
"Team member and repository member at once"). Creating a repository in a
team takes Repo Developer and above (`TeamPolicy#create_repo!`); creating a
**public** one takes Repo Admin and above (`TeamPolicy#open_source!`, the
level that `RepoPolicy#open_source!` asks to change an existing
repository's visibility). In a personal namespace the visibility is the
creator's choice.

Tickets follow these levels (`RepoConcerns::Issue`) — the issues of a
personal repository and the team tickets bound to a team repository alike —
with one exception: the ticket's author may delete it while they can still
read the repo. Authorship grants no edit rights and participation none at
all, and a public repo lets everyone read and comment but not open tickets.
Comment authors may still delete their own comments. Linking a team ticket
to the repository, or unlinking it, is Maintainer's (`RepoPolicy#bind_ticket!`);
filing a ticket into it is Developer's. A team ticket without a repository is
the team's alone: its ticket bits decide (`TeamPolicy`), the repository level
nothing.

The contractor holds No access (0): the private repository and its pull
requests are hidden like from a stranger (the team's knowledge base bits
open no repository), a public repository reads like anyone's, and an
explicit `repo_members` grant applies as to any other member.

Threshold mapping in `User` (app/models/user.rb):

```
can_read_repo?   >= 10 (READER)      — public repos short-circuit to true
can_write_repo?  >= 20 (DEVELOPER)
can_merge_repo?  >= 30 (MAINTAINER)
can_admin_repo?  >= 40 (ADMIN)
owns_repo?       >= 50 (OWNER)
```

### Repository gates

Every `RepoPolicy` gate reads the level alone (`access_at_least?`); the
author rules are the blocks the callers pass in.

| Gate | Level | Author rule |
|---|---|---|
| `read!`, `download_code!` | 10 | a public repository takes it from anyone |
| `create_comment!` | 10 | — |
| `read_ticket!` | 10 | a public repository takes it from anyone |
| `read_pull_request!`, `create_pull_request!` | 10 / 20 | any signed-in user opens a pull request on a public repository |
| `push_code!`, `create_branch!` | 20 | never on an archived repository; branch protection decides per branch |
| `create_ticket!`, `update_ticket!`, `update_ticket_main!` | 20 | — |
| `merge_pull_request!` | 20 | a protected target branch leaves it to its branch protection policy |
| `review!` | 20 | assigned reviewers only, on an open pull request not of their own (`PrReviewable#can_review?`); dismissing a verdict is `setting!` (40) |
| `update_pull_request!`, `close_pull_request!` | 30 | or the author while they can still read the repository |
| `destroy_comment!` | 30 | or the comment's author |
| `release_update!` | 30 | or the release's author with 20; creating a release is `push_code!` |
| `destroy_ticket!` | 30 | or the ticket's author while they can still read the repository |
| `bind_ticket!` (link a team ticket to the repository, unlink it) | 30 | on every repository the change touches |
| `setting!` (and `webhook!`, `deploy_key!`, members and roles) | 40 | — |
| `archive!`, `update_visibility!`, `git_gc!`, `open_source!` | 40 | — |
| `destroy!` (and transfer), `clear!` | 50 | — |

### Pull request actions

Every pull request action follows the access level alone
(`RepoConcerns::PullRequest` → `PullRequestPolicy`). The team role has no
pull request bits — `TeamPolicy` is not consulted, so the role's repository
level is the only team input.

| Action | Who |
|---|---|
| Read a pull request, comment on it | whoever may read the repository; a public repository takes it from anyone |
| Open a pull request | Developer (20); any signed-in user on a public repository |
| Review — approve, request changes, comment, submit | Developer (20), assigned reviewers only on an open pull request not of their own; dismissing somebody else's verdict is Admin (40) |
| Merge into a non-protected branch | Developer (20) — no team merge bit |
| Revert a merged pull request ([pull_request_revert.md](pull_request_revert.md)) | Developer (20) (`PullRequestPolicy#revert!`) |
| Merge into a protected branch | the branch protection policy decides (`PullRequestPolicy#merge!`); a read-only branch never |
| Edit (title, description, labels, reviewers — open pull requests only), close / reopen / toggle draft | Maintainer (30), or the author while they can still read the repository |

Who that is on a private team repository (pinned by `test/policies/repo_policy_test.rb`):

| Who | Level | Read | Open | Review | Edit / close others' | Merge (unprotected) |
|---|---|---|---|---|---|---|
| team owner (builtin) | 50 | ✓ | ✓ | ✓ | ✓ | ✓ |
| manager (builtin) | 40 | ✓ | ✓ | ✓ | ✓ | ✓ |
| maintainer (builtin) | 30 | ✓ | ✓ | ✓ | ✓ | ✓ |
| developer (builtin) | 20 | ✓ | ✓ | ✓ | — | ✓ |
| member (builtin) | 10 | ✓ | — | — | — | — |
| contractor (builtin) | 0 | — | — | — | — | — |
| contractor with an explicit Developer grant | 20 | ✓ | ✓ | ✓ | — | ✓ |
| custom role at Viewer level | 10 | ✓ | — | — | — | — |
| custom role at Maintainer level | 30 | ✓ | ✓ | ✓ | ✓ | ✓ |
| custom role without a repository level | 0 | — | — | — | — | — |

On a public repository anyone signed in may read, comment and open pull
requests; the other actions still follow the level.

### Ticket actions

Every ticket bound to a repository — a personal repository's issues and the
team tickets linked to a team repository alike — follows the access level
alone (`RepoConcerns::Issue` → `TicketPolicy`; the level is the higher of
the team role's repository role and the member's `repo_members` record, see
"Team member and repository member at once"). The team role's ticket bits
decide only a team ticket without a repository (`TeamPolicy`,
docs/design/ticket_system.md); until 2026-12-03 a bound team ticket answered
through them too, and the repository only added readers. Listing follows the
same rule (`TeamPolicy::Scope#resolve_tickets`, `Activities::ObjectScope`):
a bound ticket is read with its repository, an unbound one with the team's
read bit. An archived repository freezes the tickets bound to it like
everything else; a team ticket without a repository stays writable.

| Action | Who |
|---|---|
| Read a ticket, comment on it | whoever may read the repository; a public repository takes it from anyone |
| File a ticket into the repository | Developer (20) |
| Edit (attributes and content) | Developer (20) — participation grants nothing |
| Delete (to the recycle bin, permanently, restore) | Maintainer (30), or the author while they can still read the repository |
| Link a team ticket to the repository, unlink it | Maintainer (30) on every repository the change touches — the one left and the one joined |

Who that is on a private team repository (read / file / edit / delete / link):

| Who | Level | Read | File | Edit | Delete | Link |
|---|---|---|---|---|---|---|
| team owner (builtin) | 50 | ✓ | ✓ | ✓ | ✓ | ✓ |
| manager (builtin) | 40 | ✓ | ✓ | ✓ | ✓ | ✓ |
| maintainer (builtin) | 30 | ✓ | ✓ | ✓ | ✓ | ✓ |
| developer (builtin) | 20 | ✓ | ✓ | ✓ | own | — |
| member (builtin) | 10 | ✓ | — | — | — | — |
| contractor (builtin) | 0 | — | — | — | — | — |
| contractor with an explicit Developer grant | 20 | ✓ | ✓ | ✓ | own | — |
| developer (builtin) raised to Maintainer by a record | 30 | ✓ | ✓ | ✓ | ✓ | ✓ |
| custom role at Viewer level | 10 | ✓ | — | — | — | — |
| custom role at Maintainer level | 30 | ✓ | ✓ | ✓ | ✓ | ✓ |
| custom role without a repository level | 0 | — | — | — | — | — |
| custom role without a repository level, explicit Viewer grant | 10 | ✓ | — | — | — | — |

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
  visibility_floor      # READER(10) for public repos, else 0 (signed-in users;
                        # git without credentials only with anonymous Git access)
)
# Platform admins resolve to OWNER(50).
# Transitional fallback: repo.owner == user also resolves to 50
# (remove after the owner backfill has proven stable).
# A member locked by the team (team_members.active = false) resolves to the
# stranger's level: 10 on a public repo, else 0.
```

Direct `repo_members` records can only RAISE the level derived from team
roles, never lower it (max semantics). To restrict a team member, adjust the
team role itself. Raising one is the members page's job: the candidate list
offers a team member for the levels above their team role only, and adding
an existing member again with a higher level updates the record
(`Repos::SettingsController#create_member` → `RepoMemberPolicy#update!`)
instead of failing on the taken membership.

### The danger zone

The settings pages (general, features, members, roles, webhooks, deploy keys,
push rules, branch protection, read-only files, danger zone) open
for the `setting` gate — Repo Admin and above (`RepoPolicy#setting!`). The
LFS files list is not among them: it is a code page under the Code tab, open
to everyone who can read the repository like the commits, branches, tags and
releases pages. The
danger zone operations:

| Operation | Gate |
|---|---|
| Change visibility, archive / unarchive | Repo Admin (`RepoPolicy#update_visibility!`, `#archive!`) |
| Garbage collection | Repo Admin (`RepoPolicy#git_gc!`): `git gc` with bitmaps through Gitaly (`Repos::GarbageCollectJob`), started under the repository's GC lock (`RepoGitGc`) — pushes, merges and web file edits are refused while the lock is held (`git_gc_locked?`). The job releases the lock; the danger zone can release it by hand once it has been held for five minutes (a run whose job died); and it expires with the Gitaly call timeout. |
| Transfer to another namespace | Repo Owner (`RepoPolicy#destroy!`) plus `create_repo` on the target namespace |
| Delete | Repo Owner (`RepoPolicy#destroy!`) — in a team the team Owner role; a Manager (Repo Admin) or an explicit Admin grant cannot delete |
| Clear | Repo Owner (`RepoPolicy#clear!`): every ref, release, pull request (with its reviews, check runs and comments) and issue of the repository goes — a team ticket bound to the repository is only unbound; settings, members, webhooks, deploy keys, CI bindings, branch protection and the activity log stay. LFS objects are not purged (lfsd offers no delete API). An archived repository is unarchived first (`Repos::ClearService`). |

## Owner records

- A **personal** repository is owned through a record: its creation
  (`Repo#after_create`, same transaction as the INSERT) builds an Owner
  membership for the creator, and its last Owner record cannot be deleted
  or demoted — a personal repo never exists without an owner.
- A **team** repository gets no creator record: the creator acts by their
  team role like every member, and Repo Owner is the team owner role's. A
  team Developer who creates a repository therefore pushes to it but cannot
  make it public, delete, clear or transfer it — those stay with the team's
  Admin / Owner roles, the same levels `TeamPolicy#open_source!` asks for a
  new public repository. An Owner record on a team repository is a plain
  grant (an Owner may give it to someone); it may be removed like any other,
  and a member leaving the team loses it with the rest
  (`Teams::MemberService#revoke_team_repo_grants`).
- A **transfer** drops every repository member, Owner records included
  (`Repos::Transfer::TransferService#reset_members`): the records are
  grants of the namespace the repository leaves. In a team everyone then
  acts by their team role; a personal repository gets its new owner's
  Owner record. Nobody keeps access — or ownership — through the old
  namespace, whichever way the repository moves (team ↔ team, team ↔
  personal, personal → personal).
- Granting / revoking Owner requires an existing Owner (`RepoMemberPolicy`);
  an Admin grants and changes any level up to Repo Maintainer, and never
  changes or removes a fellow Admin's record.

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
