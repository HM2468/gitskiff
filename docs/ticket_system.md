# Ticket System — Dynamic Table Design

Ticket is the core **dynamic-schema model**. The `tickets` table holds only universal fields (title/description are field-backed via `cf_title`/`cf_description` + same-named accessors); per-type dynamic fields are defined in `ticket_types` → `fields` and stored in `field_values`.

## Phase and state

A **phase** is one of four lifecycle categories: Not started, Progressing, Resolved, or Rejected. The UI uses a phase icon and label for columns, groups, and filters.

A **state** is a workflow step defined by the team, such as Backlog or In Review. Ticket cards show states as labels with colored dots. A ticket saves its state ID and derives its phase from that state.

Each ticket type uses a state set, and its states map many-to-one onto phases. The two can never disagree, because a ticket keeps only its state and reads its phase from it: a move **by phase** (a sprint board drop, a PR / commit auto-close) lands on the phase's default state — the first state mapped to it — and picking a **state** (the ticket page's State dropdown, the API) carries the phase along. [State and phase sync](#state-and-phase-sync) lists every path and its rule. The board counts both Resolved and Rejected tickets as finished.

## Association Chain

```
Ticket (field_set_id)
  └── belongs_to :ticket_type   ← one ticket type definition
        ├── ticket_type (string)     ← "issue" / "bug" / "feature" / "question" / "chore"
        ├── ticket_state_set_id ──→ TicketStateSet → TicketState
        ├── ticket_priority_set_id ──→ TicketPrioritySet → TicketPriority
        └── has_many :ticket_fields         ← dynamic field definitions for this type
              └── has_many :ticket_field_values  ← (ticket_id, field_id) UNIQUE per ticket
```

## Table Reference

| Table | Model | Role |
|-------|-------|------|
| `tickets` | `Ticket` | Universal fields: state_id, priority_id, assignee_id, author_id, team_id, repo_id, field_set_id, ident, iid, parent/root/depth, sort, comment_count, source, deleted_at. title/description live as system fields (cf_title/cf_description) exposed via same-named Ticket accessors |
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

| field_key | value_type | issue | bug | feature | question | chore | repo_issue |
|-----------|-----------|-------|-----|---------|----------|-------|------------|
| `cf_deadline` | datetime | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| `cf_started_at` | datetime | ✓ | ✓ | ✓ | | ✓ | |
| `cf_finished_at` | datetime | ✓ | ✓ | ✓ | | ✓ | |
| `cf_plan_started_at` | datetime | ✓ | | ✓ | | | |
| `cf_story_point` | number | ✓ | | ✓ | | | |
| `cf_branch` | text | | ✓ | | | | ✓ |

`repo_issue` is reserved for repo issues (`RepoIssuesController`, always with a `repo_id`); it is hidden from the team new-ticket form.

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

- `TicketState` declares `enum :phase, …, prefix: :phase`: `state.phase_resolved?`,
  `TicketState.phase_resolved`. `Ticket` delegates the value (`ticket.phase`)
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
| **By state** → the phase follows | The ticket page's State dropdown (`ticket-state` controller → `TeamTicketsController#update`), the API v2 / MCP `state_id` update — both go through `Tickets::UpdateService` | The chosen state is kept as is, default or not; the phase is simply that state's afterwards. |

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
  and published. The sprint board adds two confirmations of its own on top
  (rejecting a ticket; resolving one with unfinished children, where the sent
  count must match); the State dropdown applies the same effects without
  asking.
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
- **Query path**: `Search::Query.new(q, ticket: true)` classifies input into `:none` / `:ident` / `:substring` / `:fulltext`. `:fulltext` (English) goes through `Search::Tickets::FullTextService`, which joins the snapshot on an exact-phrase tsquery (`Query#tsquery_sql`: lexemes in the query's order with the original word gaps, stop words skipped but their positions counted, stemming applied — `How MCP works` matches the same wording, never the same words scattered across a ticket) on top of the caller's policy-scoped relation — relevance-ordered (`ts_rank_cd`, title weight A before description weight B), with an explicit user sort kept and relevance as tiebreaker. CJK and stop-word-only queries, `#123` / identifier input, recycle-bin and personal-repo / cross-team lists keep the previous title substring / ident-prefix behavior. Lists never select the rank expression, so counts stay plain `COUNT(*)`.
- **Hit feedback**: while a `q` is active the list marks where each row matched (`Search::Tickets::Headlines`, one snapshot fetch for the current page): the title with its hits marked, plus the one line of the description holding the hits when the match lives there; hits are the query phrase as a whole (`Search::Highlight::Phrase`, the same rule KB search uses — `git-hook` marks as one span), and substring queries mark the literal text. The row link carries `?q=`, and the ticket show page marks the phrase in the description with the shared `search-highlight` Stimulus controller (the same one KB documents use) and scrolls the first hit into view. The list also shows a result count and a dedicated no-match empty state.

## System TicketField Protection

`TicketField#before_update` blocks changes to `field_key`, `value_type`, `name_i18n_key`, `is_system`, `ticket_field_set_id` (storage identity must stay stable). System fields and system ticket types are otherwise editable and their field records deletable.
`TicketField` destroy is unrestricted, but `TicketTypes::SettingsService` never deletes the structural `cf_title` / `cf_description` fields.
`TicketType#before_destroy` blocks deletion of any `is_system=true` record (system types: editable, never deletable).
