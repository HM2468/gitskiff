# Ticket System — Dynamic Table Design

> The user-facing rules of this document are also the user manual's `tickets`, `ticket_states`, `ticket_types` pages (`/manual/<page>`, text in `config/locales/manuals.*.yml`). A rule change updates both.

Ticket is the core **dynamic-schema model**. The `tickets` table holds only universal fields (title/description are field-backed via `cf_title`/`cf_description` + same-named accessors); per-type dynamic fields are defined in `ticket_types` → `fields` and stored in `field_values`.

## Rules that always apply

Ticket is the core **dynamic-schema model**: `tickets` holds only universal columns; per-type fields are defined in `ticket_fields` (via `ticket_types`) and stored in `ticket_field_values`. 

- Association name is `ticket_type` (`belongs_to :ticket_type, foreign_key: :field_set_id`) everywhere.
- Write a field value to the column matching `ticket_fields.value_type` (`value_num` / `value_dt` / `value_bool` / `value_int` / `value_ints` / `value_text`); one row per (ticket, field).
- Lists must preload values: `includes(:ticket_field_values, ticket_type: :ticket_fields)` — no per-ticket field lookups.
- Phases: `not_started` / `progressing` / `resolved` / `rejected` — value = `ticket_phases.*` key = English label, from the `TicketState` enum (`phase_` prefix: `phase_resolved?`, `Ticket.phase_resolved`); `TicketState.phase_*` and `Ticket.phase_*` are scopes — a single value is `TicketState.phases[:resolved]`; use `TicketAttributes::STATE_PHASES` / `UNFINISHED_PHASES` / `FINISHED_PHASES`, never literal values or another set of phase labels. Show a phase as `ticket_phase_tag` (icon + label, `--phase-*` color), never like a state pill. See docs/design/ticket_system.md "Phases".
- A field's storage identity (`field_key`, `value_type`, `name_i18n_key`, `is_system`, `ticket_field_set_id`) never changes; system ticket types are never deleted; `cf_title` / `cf_description` are never deleted.
- A ticket's kind comes from `team_id`, never from `repo_id`: a team ticket (`team_id > 0`) belongs to its team whether or not it is bound to a repository (`repo_id` is only the binding — page, nesting, ident and API stay the team's); only a personal-repository issue (`team_id` 0, the `repo_issue` type, which no team uses) belongs to its repository. Permissions do follow the binding: a ticket bound to a repository — team ticket or personal issue — answers through the repository access level (`RepoConcerns::Issue`), a team ticket without one through the team role's ticket bits; linking or unlinking a team ticket is Repo Maintainer's (`bind_ticket`). Branch on `team_scoped?`, not `in_repo?`. In the UI a team's tickets are **Tickets** (中文 **工作项**) everywhere, a team repository's tab included; only a personal repository has **Issues**. See docs/design/ticket_system.md "Repository binding" and docs/design/repo_permissions.md "Ticket actions".
- Idents are Jira-style `KEY-NUMBER` (`ISSUE-12`): `Ticket#ident` is computed from `ticket_type.ident_key` + `tickets.ident_iid` (allocated on create and on a type change, counted per team + type — team repository issues included, so an ident is unique within its team; per repository + type only for personal-repository issues); there is no ident column — look up one ticket of a team with `Ticket.where_team_ident(team, ident)` / `find_by_team_ident`, batches on an already-scoped relation with `where_idents`, parse with `Ticket.parse_ident`, and preload `ticket_type` wherever idents are listed. The ident regexes live in `Gitskiff::Regex` (`TICKET_IDENT*`). See docs/design/ticket_system.md "Idents".
- **No `description_json`** on tickets — Markdown editor only, no JSON rich-text structure

## Phase and state

A **phase** is one of four lifecycle categories: Not started, Progressing, Resolved, or Rejected. The UI uses a phase icon and label for columns, groups, and filters.

A **state** is a workflow step defined by the team, such as Backlog or In Review. Ticket cards show states as labels with colored dots. A ticket saves its state ID and derives its phase from that state.

Each ticket type uses a state set, and its states map many-to-one onto phases. The two can never disagree, because a ticket keeps only its state and reads its phase from it: a move **by phase** (a sprint board drop, a PR / commit auto-close) lands on the phase's default state — the first state mapped to it — and picking a **state** (the ticket page's State dropdown, the API) carries the phase along. [State and phase sync](#state-and-phase-sync) lists every path and its rule. The board counts both Resolved and Rejected tickets as finished.

## Association Chain

```
Ticket (field_set_id)
  └── belongs_to :ticket_type   ← one ticket type definition
        ├── ticket_type (string)     ← "issue" / "bug" / "feature" / "vulnerability" / "chore"
        ├── ticket_state_set_id ──→ TicketStateSet → TicketState
        ├── ticket_priority_set_id ──→ TicketPrioritySet → TicketPriority
        └── has_many :ticket_fields         ← dynamic field definitions for this type
              └── has_many :ticket_field_values  ← (ticket_id, field_id) UNIQUE per ticket
```

## Table Reference

| Table | Model | Role |
|-------|-------|------|
| `tickets` | `Ticket` | Universal fields: state_id, priority_id, assignee_id, author_id, team_id, repo_id, field_set_id, ident_iid (the ticket's number within its type; the ident `KEY-NUMBER` is computed from it and the type's `ident_key`, see Idents), parent/root/depth, sort, comment_count, source, deleted_at. title/description live as system fields (cf_title/cf_description) exposed via same-named Ticket accessors |
| `ticket_types` | `TicketType` | One row per ticket type. `ticket_type` string key (e.g. `"issue"`), `is_system=true` rows are protected. Also `TicketType < TicketType` alias exists. |
| `ticket_fields` | `TicketField` | TicketField definitions scoped to a `ticket_field_set_id`. `is_system=true` rows are immutable. `sortable` / `searchable` flags mark fields that support ORDER BY / filtering. |
| `ticket_field_values` | `TicketFieldValue` | One row per (ticket, field). UNIQUE(ticket_id, field_id). Multi-column typed storage: `value_text`, `value_num`, `value_dt`, `value_int`, `value_bool` — each has its own index. |
| `ticket_state_sets` | `TicketStateSet` | State set definitions, 3 presets (Kanban / Scrum / Linear) |
| `ticket_states` | `TicketState` | State rows belonging to a state set |
| `ticket_priority_sets` | `TicketPrioritySet` | Priority set definitions, 3 presets (Severity / P-Level / Urgency) |
| `ticket_priorities` | `TicketPriority` | Priority rows belonging to a priority set |

## Rails Association (canonical form)

```ruby
# Ticket
belongs_to :ticket_type, foreign_key: :field_set_id   # use this name everywhere
has_many   :ticket_field_values

# TicketType
has_many :tickets, foreign_key: :field_set_id
has_many :ticket_fields

# TicketField  (table: ticket_fields)
belongs_to :ticket_type
has_many   :ticket_field_values

# TicketFieldValue  (table: ticket_field_values) — UNIQUE(ticket_id, field_id)
belongs_to :ticket
belongs_to :ticket_field
```

## field_values Write Rule

Dispatch by `fields.value_type`:

| value_type | Column written |
|-----------|----------------|
| `number` | `value_num` (numeric) |
| `date`, `datetime` | `value_dt` |
| `boolean` | `value_bool` |
| `user`, `enum`, `relation` | `value_int` (single option/user id) |
| `multi_enum` | `value_ints` (bigint[], option ids; GIN index, filter with `value_ints && ARRAY[...]`) |
| `text`, `textarea`, `url` | `value_text` |

| field_key | value_type | issue | bug | feature | vulnerability | chore | repo_issue |
|-----------|-----------|-------|-----|---------|---------------|-------|------------|
| `cf_deadline` | datetime | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `cf_started_at` | datetime | ✓ | ✓ | ✓ | | ✓ | |
| `cf_finished_at` | datetime | ✓ | ✓ | ✓ | | ✓ | |
| `cf_plan_started_at` | datetime | ✓ | | ✓ | | | |
| `cf_story_point` | number | ✓ | | ✓ | | | |
| `cf_branch` | text | | ✓ | | | | ✓ |

`repo_issue` is reserved for personal-repository issues (`Repos::IssuesController`, `team_id` 0, always with a `repo_id`); a team never uses it — it is hidden from the team new-ticket form and excluded from `TicketType.for_team`.

Behavior-driven system fields only (deadline drives the overdue scope and
schedule inheritance; started/finished/plan_started drive stats and export;
branch drives PR close linkage on repo tickets). Presentation-only fields
belong to custom fields. Pinned is NOT a field: it will be a ticket↔user
many-to-many association.

### Sprint-managed due date

While a ticket's sprint exists and has an `end_date`, the sprint owns
`cf_deadline` (model layer, `Ticket#sprint_managed_deadline?`):

- Assigning the sprint (any write path: ticket update/create, planning bulk
  move, complete rollover) syncs `cf_deadline` to `end_date` **end of day**;
  a changed sprint `end_date` re-syncs every sprint ticket
  (`Sprint#sync_ticket_deadlines!`). Clearing `end_date` leaves the due
  dates untouched — the lock lifts by itself.
- After each sync, `cf_plan_started_at` / `cf_started_at` values falling
  after the new deadline are cleared (`nil`).
- User submissions for `cf_deadline` are rejected with 422
  (`Tickets::CustomizeService` guard), rolling back the whole save;
  service-generated values (field defaults, parent schedule inheritance —
  `generated: true`) are dropped in favor of the sprint value instead of
  failing the save.
- Leaving the sprint (backlog move, sprint delete, complete without
  rollover) keeps the synced due date and re-enables manual edits. A sprint
  without an `end_date` never manages the field.

## Sprint Association

A ticket belongs to at most one sprint (`tickets.sprint_id`, single FK — no
multi-sprint membership). All association rules live in the model layer;
services and controllers only call in. The sprint side — its status
lifecycle, completion rollover and the planning page — is described in
[Sprints](sprints.md).

### Membership and backlog

- Backlog membership is the `Ticket.unscheduled` scope (`sprint_id IS NULL`).
  The planning backlog is that scope plus the `not_started` / `progressing` phase filter
  (`Sprints::PlanningService`); scheduled tickets never appear in it.
- Detaching to the backlog (planning move with a blank sprint, complete
  without a rollover target, sprint delete) nulls `sprint_id` and keeps
  every field value as-is.
- Repo transfer writes `sprint_id: 0`, not `NULL` (historical quirk): the
  scope SQL treats it as not-in-backlog exactly as before, and every
  predicate goes through the `sprint` association, so it reads as unmanaged.

### Assignment validation

`Ticket#sprint_assignment_validate` fires only when `sprint_id` **changes**
(`will_save_change_to_sprint_id?`):

- the sprint must belong to the ticket's team — an unknown id fails the same
  way (`:not_in_team`);
- team-less (personal-repo) tickets never join sprints (`:not_available`);
- the sprint must not be `completed` (`:completed`).

Because the check is change-gated, a completed sprint permanently keeps the
tickets that were inside it when it completed — re-saving them never fails.

### Where the due-date sync runs

Two entry points keep `cf_deadline` in step, one per write style:

- **Save-driven writes** (ticket create/update through
  `Tickets::CreateService` / `UpdateService`, any direct model save) hit the
  `after_save` callback `sync_sprint_deadline!` on every `sprint_id` change.
- **Bulk writes** (`update_all` bypasses callbacks): the planning move and
  the complete-rollover go through `Sprint#attach_tickets!`, which assigns
  the sprint and re-syncs its tickets in one step. Backlog detach stays with
  the callers — the due date keeps its synced value there.
- A changed `end_date` re-syncs from `Sprints::UpdateService`
  (`Sprint#sync_ticket_deadlines!`, active tickets only, one ticket at a
  time — the deadline `field_id` differs per ticket type).

## Phases

A ticket stores only its state (`tickets.state_id`); its **phase** is the
phase of that state (`ticket_states.phase`), one of four fixed values. A
phase has one name everywhere — value, i18n key and English label:

| Value = `ticket_phases.*` key | en | zh-CN | Meaning |
|---|---|---|---|
| `not_started` | Not started | 未开始 | Nobody works on it yet |
| `progressing` | Progressing | 推进中 | Work is under way |
| `resolved` | Resolved | 已解决 | Done (PR / commit auto-close lands here) |
| `rejected` | Rejected | 已拒绝 | Ended without being done (canceled, not planned) |

- `TicketState` declares `enum :phase, …, prefix: :phase`: the predicate
  `state.phase_resolved?` and the scope `TicketState.phase_resolved`, which is
  a relation — `TicketState.phase_*` never returns a value; a single value is
  `TicketState.phases[:resolved]`. `Ticket` delegates the value (`ticket.phase`)
  and the predicates (`ticket.phase_resolved?`) and has the matching scopes
  (`Ticket.phase_resolved`, plus `not_finished` = `not_started` +
  `progressing`). The lists are `TicketAttributes::STATE_PHASES`,
  `UNFINISHED_PHASES` and `FINISHED_PHASES` — never spell the values out in
  code.
- States are team vocabulary; phases are system categories, and the UI never
  shows them alike: a phase is its icon + label (`ticket_phase_tag`,
  `TicketPhasesHelper`) in its color (`--phase-*` tokens, the same in every
  theme); a state is the dot + title pill.
- The values are part of the public API v2 (`TicketState.phase`, the
  `/user/tickets` `state` filter and its `X-Count-<Phase>` headers) and of the
  webhook ticket object (`state`).

### State and phase sync

States map many-to-one onto phases (`ticket_states.phase`). A ticket keeps
only one of the two — `tickets.state_id` — and **reads** its phase from that
state (`Ticket#phase`, the `phase_<phase>?` predicates, the `Ticket.phase_*`
scopes), so there is nothing to keep in step and the two cannot disagree.
Every write is one of two directions:

| Direction | Paths | Rule |
|---|---|---|
| **By phase** → the ticket gets a state | Sprint board drop (`Tickets::ChangePhaseService`); a new ticket with no state given (`Tickets::CreateService`); PR and commit auto-close (`Ticket#close_by_pull_request`, `#close_by_commit`); closing a parent's open children (`Ticket#close_open_children`); tickets moved between a team and outside it (`TicketStates::CreateTemplateService#remap_states_by_phase`) | The ticket lands on the phase's **default state**: the first state mapped to that phase by `serial` — `TicketStateSet#entry_state(phase)`, reached from a type through `TicketType#entry_state`. |
| **By state** → the phase follows | The ticket page's State dropdown (`ticket-state` controller → `Teams::TicketsController#update`), the API v2 / MCP `state_id` update — both go through `Tickets::UpdateService` | The chosen state is kept as is, default or not; the phase is simply that state's afterwards. |

What follows from this:

- A drop onto the column the ticket is already in is a no-op whatever its
  state there: `ChangePhaseService` answers success without touching the
  ticket, so a move by phase never re-points a ticket to the default state of
  a phase it already belongs to.
- The effects of a state change live in the model, so every path gets them:
  `Ticket#handle_state_change` (after_update) resolves a ticket's unfinished
  descendants when its new state is resolved — onto the *resolved* default
  state, with `update_all`, so nothing further fires for them — and the
  `CHANGED_STATE` activity and the `ticket.state_changed` event are recorded
  and published. The sprint board adds one confirmation of its own on top
  (resolving a ticket with unfinished children, where the sent count must
  match); the State dropdown applies the same effects without asking.
- `state_to_any` is descriptive only: nothing validates a transition, and the
  default state a phase move lands on is always reachable.
- Editing a custom state set cannot desync a ticket:
  `TicketStates::SettingsService` refuses to change the phase of, or delete,
  a state that tickets or operate logs still reference, and every phase must
  keep at least one state. Reordering states may change which state is a
  phase's default; existing tickets keep theirs.
- Tickets that move between a team and outside it are remapped by phase —
  the same phase in the other state set, on its default state — never into
  another phase.

## Idents

A ticket is referenced Jira-style, `KEY-NUMBER` (`ISSUE-12`): the key of
its ticket type (`ticket_types.ident_key`) and the ticket's own number
(`tickets.ident_iid`). Nothing is stored for the ident itself —
`Ticket#ident` (the `Ident` concern) builds it from the two columns, so
renaming a type's key relabels every one of its tickets at once and no
ticket ever carries a stale ident. Web routes and API v2 paths use it
(`to_param`); the bare ident is the reference everywhere — Markdown links
`ISSUE-12`, commit messages link, close and comment tickets with `ISSUE-12`
or a ticket URL — and the UI, mail and notifications show it without any
prefix (`Gitskiff::Regex::TICKET_IDENT_REFERENCE` is the prose shape: not
glued to a word, path or dash). A ticket is looked up either by its id
(web routes, foreign keys) or by its ident — never by a bare number
(`#12`), which is unique only within a type.

- **Key**: 2–5 characters, a letter first, uppercase letters / digits
  (`TicketType::IDENT_KEY_PATTERN`), unique among the types a team can use —
  its own rows plus the global system templates it falls back to, a system
  copy standing in for its template — and among the global templates
  (validated by the model, two partial unique indexes on
  `ticket_types.ident_key`). A blank key defaults to the **letters** of the
  type name, never a digit (`"Epic 2"` → `EPIC`, `"2024 roadmap"` →
  `ROADM`); a taken default is reported, not suffixed.
- **Numbering**: `ident_iid` is allocated on create — from the counting
  scope's `ticket_ident_counters` row, one atomic upsert that only grows
  (continuing from the scope's maximum if a number was written directly),
  backstopped by a partial unique index — and again when a ticket changes type (its old
  number is unique only within the old type: ISSUE-3 becomes BUG-8). The
  scope is the **team and the type** for every team ticket, the issues of
  a team repository included (`team_id > 0`,
  `idx_tickets_team_type_ident_iid`), so an ident is unique within its
  team; it is the **repository and the type** only for personal-repository
  issues (`team_id` 0, `idx_tickets_repo_type_ident_iid`). Binding a team
  ticket to a repository or unbinding it keeps its number. A number is
  never reused: soft-deleted tickets keep theirs, and a permanently deleted
  ticket's number stays taken in the counter. A raw `insert_all` bypasses
  the hook — give the number explicitly.
- **Lookups** (class methods on `Ticket`, chainable relations): one ticket
  of a team is `where_team_ident(team, ident)` / `find_by_team_ident` — the
  key resolves to the team's type (`TicketType.for_team`), the number to
  that type's ticket in the team. `where_idents([…])` / `where_ident` /
  `find_by_ident` join the owning type and match `(ident_key, ident_iid)`
  pairs on a relation that is already one scope (a team's tickets, a
  repository's issues, a policy scope) — batches of idents, and
  personal-repository issues. `Ticket.parse_ident` returns `[key, number]`
  (case-insensitive, a leading `#` tolerated) or nil. Never query an ident
  with `where(ident:)` — there is no such column.
- **Markdown references**: `ISSUE-12` resolves with `find_by_team_ident` in
  a team, `repo.issues.find_by_ident` in a personal repository; there is no
  `#12` number reference.
- **Search box** (ticket lists): `Search::Query` classifies the input with
  `TICKET_IDENT_QUERY`. A full ident in any case, `#` optional (`ISSUE-12`,
  `issue-12`, `#ISSUE-12`), is an exact lookup (`where_team_ident` on the list's
  relation; `where_ident` on a personal repository's issues) — never a prefix or title match. A number alone
  (`#12`, `12`) names no ticket, since it is unique only within a type;
  it and everything else, a bare key (`ISSUE`) included, is searched as
  text (full-text / substring, see Full-text search).
- **Commit messages** (`Git::ProcessCommitMessagesJob`, on push): with the
  team repository's **Link Tickets from Commit Messages** switch
  (`commit_ticket_link_enabled`, bit 2**5, off by default) a commit whose
  message opens with a bracketed ident (`[ISSUE-12] Fix the login
  redirect`, `Gitskiff::Regex::COMMIT_TICKET_PREFIX`) is linked to that
  ticket, looked up with `find_by_team_ident` in the repository's team
  (`Tickets::CommitPrefixLinker`). Commits pushed before the switch was
  turned on are linked by `bin/rails 'tickets:link_commit_prefixes[team/repo]'`.
  Independently of the switch,
  `Gitskiff::TicketExtractor` runs the explicit commands (`link` / `close` /
  `comment` / `state to <title>` followed by idents or ticket URLs); a bare
  ident without a command links nothing.
- **Pickers** (PR ticket candidates, recycle bin, filter service):
  `Ticket.fuzzy_search` matches as the user types — a type key or ident
  prefix (`ISSUE`; `ISSUE-1` → ISSUE-1, ISSUE-10 … ISSUE-19, ISSUE-100 …),
  OR-ed with the title substring match. A bare number (`123`, `#123`)
  matches titles only — it is unique only within a type.
- **Shapes** live in `Gitskiff::Regex` (`TICKET_IDENT_KEY`, `TICKET_IDENT`,
  `TICKET_IDENT_PATTERN`, `TICKET_IDENT_QUERY`, `TICKET_IDENT_PREFIX`) — the
  one source for the model validation, Markdown references, commit-message
  parsing, comment linking and search.

## Repository binding and pull request links

A ticket belongs to **one repository at most** (`tickets.repo_id`, `0` =
unbound) and a pull request links **many tickets** (`ticket_links` rows with
`source_type = 'PullRequest'`: `ticket_id` is the pull request id, `target_id`
the ticket id — `TicketLink#pull_request` / `#target_ticket`, read from the
pull request through `related_ticket_links` → `related_tickets` and from the
ticket through `linked_pull_requests`). The binding is what makes a link
possible: only the active tickets bound to a repository can be linked from its
pull requests.

What a ticket **is** comes from `team_id`, never from `repo_id`
(`team_scoped?`, not `in_repo?`):

| Kind | Owner | `repo_id` | Where it is set |
|---|---|---|---|
| Team ticket (`team_id > 0`, any team type) | the team | a repository of its team, or `0` — a binding only | The **Repository** dropdown of the new-ticket form (preselected from a team repository's Tickets tab, `?repo_id=`) and of the ticket detail page (`shared/_repo_select_list`; `Teams::TicketsController#update_repo`, `PUT /:team/tickets/:id/repo` → `Tickets::UpdateService` with `ticket.repo_id`); `POST /api/v2/…/repos/…/issues` on a team repository. The API v2 team ticket update does not expose it |
| Personal-repository issue (`team_id` 0, `repo_issue` type) | the repository | the repository, always | `Repos::IssuesController` / `POST …/issues` on a personal repository — required |

Binding or unbinding a team ticket changes nothing but the binding: its page
(the team ticket page), its number, its place in the ticket tree and the team
API all stay. Its permissions do change with it (`TicketPolicy`): a **bound**
team ticket follows the repository access level exactly like a personal
repository's issue (`RepoConcerns::Issue`, docs/design/repo_permissions.md "Ticket
actions") — the higher of the team role's repository role and the member's
`repo_members` record, never the team ticket bits — read with Repo Viewer,
file and edit with Repo Developer, delete with Repo Maintainer or as the
author; an **unbound** team ticket follows the team role's ticket bits
(`TeamPolicy`). Listing follows the same rule
(`TeamPolicy::Scope#resolve_tickets`). A team repository's **Tickets** tab
(`/:namespace/:repo/tickets`) lists the team tickets bound to it; their pages
and actions stay the team's. Deleting a team repository unbinds its tickets;
deleting a personal repository deletes its issues.

Binding rules (`Tickets::UpdateService`): the repository must be one of the
team's (`valid_repo?`), and linking or unlinking is Repo Maintainer's on
every repository the change touches — the one left and the one joined
(`can?(:bind_ticket, repo)`, `RepoPolicy#bind_ticket!`) — besides
`update_main` on the ticket; filing a new ticket into a repository is Repo
Developer's (`CreateService#can_create?`). `0` clears the binding. The detail
page's **Repository** dropdown lists the repositories the user may link to,
and stays a plain label for a binding they cannot change. Existing unbound
tickets stay unbound until a user binds them — nothing backfills them. A team
ticket's web page is always under the team's tickets, a personal-repository
issue's under the repository's issues (`TicketRoutesHelper#ticket_page_path`,
`SerializerHelpers#ticket_html_url`).

### Which tickets a pull request may link

`PullRequest.linkable_tickets_for(repo, user)` is the one rule behind every
entry point — the PR sidebar **Linked tickets** dropdown
(`Repos::PullRequests::TicketCandidatesController`), the new-PR form, body mentions,
commit messages and the API:

- Scope: `repo.issues.active` — the tickets bound to the repository that are
  not in the recycle bin.
- Who sees them: whoever may read the repository — the repository access
  level, through `TeamPolicy::Scope#resolve_repo_issues` for team members
  and `RepoPolicy#read_ticket?` for everyone else; a public repository offers
  its tickets to anyone, a private one to nobody without a user.

Explicit links (dropdown, `related_ticket_ids`) and implicit links (body /
commit mentions, `PullRequestTickets#sync_related_tickets_from_body`) coexist
in the same `ticket_links` rows: a link made from the dropdown is not mentioned
in the body, so a body edit never removes it — only a ticket the old body
mentioned and the new one no longer does is unlinked by a body change.

### What a viewer sees

`PullRequest#readable_related_tickets(user)` lists the linked tickets the
viewer may read (`user.can?(:read, ticket)`), without the recycled ones — open
tickets (`not_started` / `progressing`) first, finished ones (`resolved` /
`rejected`) after, each group by `ident`. The PR sidebar and the API detail
(`tickets`) both list exactly these: a link to a ticket the viewer cannot read
is never shown, only counted in the sidebar. Callers preload what the rows
need (`repo`, `ticket_state`, `ticket_field_values`).

### Full-set sync

`PullRequest#sync_related_tickets(ids, user)` is what the sidebar dropdown and
the API `related_ticket_ids` update go through (`PullRequests::UpdateService`).
The given ids are the **full set** of the links the user sees:

- `manageable` — the readable linked ids: one missing from the set is
  unlinked. A ticket bound to another repository since (or unbound) still
  counts: the user sees it and may remove it, though it can no longer be added.
- `addable` — the given ids that are linkable; only these are added.
- Links out of the user's reach (a private ticket) are kept untouched.
- An unlinkable id is ignored (Web — the rows are re-rendered from the
  server's truth, no flash) or refused with 422 (API, without saying which
  id).

It answers whether anything changed. Merged pull requests keep the links they
were merged with (the service skips the sync; the API answers 422 when the
set would change). `close_related_ticket` — resolving every linked ticket on
merge (`PullRequestMerge#close_related_tickets_after_merge`) — is unchanged
and applies to implicit and explicit links alike.

**Stale association pitfall.** `PullRequest#related_ticket_ids` reads the
table (`related_ticket_links.scope.pluck`): once `related_tickets` was loaded
in a request (`readable_related_tickets` loads it) the in-memory list answers
`pluck`, and preloading never refreshes a loaded association — the Web
controller resets both associations before it preloads them again.

### API v2 and MCP

- `GET …/pulls/{iid}`: `tickets` — the readable links (`LinkedTicket`: `id`,
  `ident`, `title`, `phase`, `html_url`).
- `POST …/pulls` / `PATCH …/pulls/{iid}`: `related_ticket_ids` — the full set
  (create adds to the links the body mentions). Every id must be linkable or
  a linked ticket the token owner sees, otherwise 422 `validation_failed` on
  `related_ticket_ids`, without leaking which id. A merged pull request keeps
  its links: the same set is accepted, any other answers 422.
- The MCP tools `create_pull_request` / `update_pull_request` carry the same
  field.

## Query Patterns

### Search index

`ticket_searches` is a one-to-one snapshot of team ticket titles and
descriptions. PostgreSQL generates an English weighted tsvector (title A,
description B), indexed with GIN. `TicketFieldValue` after-save and
after-destroy callbacks upsert the snapshot in the source transaction,
resolving `cf_title` and `cf_description` by the ticket's dynamic field set.
Unchanged content does not rewrite the snapshot. Personal-repo tickets
(`team_id = 0`) are excluded. Physical ticket deletion cascades through
the foreign key; recycling and restoration leave the snapshot intact.

Run migration `20261120000001` manually before using these callbacks, then
run `bin/rails search:tickets:backfill` (or
`bin/rails 'search:tickets:backfill[TEAM_ID]'`). The task reads both fields
in one query per batch, is idempotent, and can be interrupted and rerun.
It locks source tickets before reading values to serialize concurrent
index updates. Batch writes bypassing model callbacks require another
backfill. Search integration into ticket lists is a subsequent rollout
step after migration and backfill; this stage only maintains the index.

```ruby
# Read a single field value (single ticket)
ticket.field_value_for('cf_deadline')&.value_dt

# Bulk-load field values for a ticket list (no N+1)
tickets.includes(:ticket_field_values, ticket_type: :ticket_fields)
# then in memory: ticket.field_values.find { |fv| fv.field_id == field.id }

# Sort by a dynamic field (hits idx_fv_dt composite index)
Ticket.joins(<<~SQL).order("fv.value_dt ASC NULLS LAST")
  LEFT JOIN ticket_fields f
    ON f.ticket_field_set_id = tickets.field_set_id
   AND f.field_key = 'cf_deadline'
  LEFT JOIN ticket_field_values fv
    ON fv.ticket_id = tickets.id
   AND fv.field_id = f.id
SQL

# Filter by a boolean dynamic field
Ticket.joins(<<~SQL)
  INNER JOIN ticket_fields f
    ON f.ticket_field_set_id = tickets.field_set_id
   AND f.field_key = 'cf_security_hole'
  INNER JOIN ticket_field_values fv
    ON fv.ticket_id = tickets.id
   AND fv.field_id = f.id
   AND fv.value_bool = true
SQL
```

## Search Index

Team tickets (title + description) are full-text searchable through the `ticket_searches` snapshot table (1:1 with `tickets`, PK `ticket_id`):

- **Write path**: `TicketFieldValue` `after_save` / `after_destroy` callbacks (only rows whose field_key is `cf_title` / `cf_description`) re-upsert the snapshot via `Search::TicketIndexer` in the same transaction — covering Web, inline, API and MCP writes. The upsert is a no-op when title/body/team are unchanged (`IS DISTINCT FROM` guard), and destroying the ticket cascades the snapshot row (FK). Personal-repo issues (`team_id = 0`) are not indexed.
- **Repair path**: writes that bypass callbacks (`insert_all`, `update_columns`, seeds) are covered by `bin/rails search:tickets:backfill[team_id]` — batched, idempotent, resumable; no argument backfills every team.
- **Query path**: `Search::Query.new(q, ticket: true)` classifies input into `:none` / `:ident` / `:substring` / `:fulltext`. `:fulltext` (English) goes through `Search::Tickets::FullTextService`, which joins the snapshot on an exact-phrase tsquery (`Query#tsquery_sql`: lexemes in the query's order with the original word gaps, stop words skipped but their positions counted, stemming applied — `How MCP works` matches the same wording, never the same words scattered across a ticket) on top of the caller's policy-scoped relation — relevance-ordered (`ts_rank_cd`, title weight A before description weight B), with an explicit user sort kept and relevance as tiebreaker. `:ident` input (a full ident) is an exact lookup (`Ticket.where_team_ident`, see Idents). CJK and stop-word-only queries, recycle-bin and personal-repo / cross-team lists keep the title substring behavior. Lists never select the rank expression, so counts stay plain `COUNT(*)`.
- **Hit feedback**: while a `q` is active the list marks where each row matched (`Search::Tickets::Headlines`, one snapshot fetch for the current page): the title with its hits marked, plus the one line of the description holding the hits when the match lives there; hits are the query phrase as a whole (`Search::Highlight::Phrase`, the same rule KB search uses — `git-hook` marks as one span), and substring queries mark the literal text. The row link carries `?q=`, and the ticket show page marks the phrase in the description with the shared `search-highlight` Stimulus controller (the same one KB documents use) and scrolls the first hit into view. The list also shows a result count and a dedicated no-match empty state.

## System TicketField Protection

`TicketField#before_update` blocks changes to `field_key`, `value_type`, `name_i18n_key`, `is_system`, `ticket_field_set_id` (storage identity must stay stable). System fields and system ticket types are otherwise editable and their field records deletable.
`TicketField` destroy is unrestricted, but `TicketTypes::SettingsService` never deletes the structural `cf_title` / `cf_description` fields.
`TicketType#before_destroy` blocks deletion of any `is_system=true` record (system types: editable, never deletable).
