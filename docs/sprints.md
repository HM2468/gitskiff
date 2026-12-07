# Sprints — status lifecycle and planning

> The user-facing rules of this document are also the user manual's `sprints` page (`/:username/home/manual/<page>`, text in `config/locales/manuals.*.yml`). A rule change updates both.

A sprint is a team-owned time box (`sprints` table, `Sprint` model): a title,
an optional goal, plan dates and a set of tickets. Teams work with sprints on
the team Sprints page (`/:team/home/sprints`), the Backlog Planning page
(`/:team/sprints/planning`), the phase board on the team home page
(`/:team/home/sprint_tickets`) and the sprint switcher on a ticket. A
sprint's status changes only when a team member starts, completes or
reopens it on those pages — no job moves it on its own and no API exposes
the transition.

Read this before changing `Sprint`, `app/services/sprints/`,
`TeamSprintsController`, `app/views/team_sprints/`, `TeamHomeController#sprint_tickets`
or `app/views/team_home/`. How a ticket joins a
sprint and how a sprint takes over its tickets' due date is the ticket side
of the design: [Sprint Association](ticket_system.md#sprint-association).

## Data model

| Column | Role |
|--------|------|
| `team_id` | Owning team. `title` is unique per team. |
| `status` | `planned` / `active` / `completed`, default `planned`; owned by the AASM state machine and changed only by its events. |
| `start_date`, `end_date` | Plan dates — calendar dates that are never converted between time zones. `end_date` must not be before `start_date`. |
| `started_at` | Set when the sprint is started; kept across a reopen. |
| `completed_at` | Set on completion, cleared on reopen. |
| `description` | Goal, plain text (the show page preserves line breaks). |

## Status lifecycle

```mermaid
stateDiagram-v2
    [*] --> planned: create
    planned --> active: start
    active --> completed: complete
    completed --> active: reopen
```

| Transition | Route | Guard | Effect | Event |
|------------|-------|-------|--------|-------|
| **start** `planned → active` | `POST /:team/sprints/:id/start` | `may_start?` | `started_at = now` | `sprint.started` |
| **complete** `active → completed` | `POST /:team/sprints/:id/complete` | `may_complete?`, valid rollover target | Unfinished tickets roll over, `completed_at = now` | `sprint.finished` |
| **reopen** `completed → active` | `POST /:team/sprints/:id/reopen` | `may_reopen?` | `completed_at = nil`, tickets stay where they are | — |

Each transition is one service (`Sprints::StartService`, `CompleteService`,
`ReopenService`) called from `TeamSprintsController`. On success the
controller redirects back to the referring page (the Sprints list as the
fallback) with a flash notice; every failure — no `update_sprint` permission
(403), unknown sprint (404), wrong state or invalid rollover target (422) —
redirects the same way with the message as a flash alert.

### How a sprint changes status

Status changes are **manual and Web-only** — neither automatic nor exposed
to the API:

- **Never automatic.** No job, cron entry (`config/sidekiq_cron.yml`),
  callback, event listener or date rule starts, completes or reopens a
  sprint: the only callers of `start!` / `complete!` / `reopen!` are the
  three lifecycle services. Reaching `start_date`, passing `end_date` or
  closing the last ticket changes nothing — the dates only order the lists,
  prefill new sprints, feed the "N days overdue" hint and own the
  sprint-managed due date.
- **Triggered from the Web pages only.** A signed-in team member with
  `update_sprint` submits one of the three lifecycle forms on the Sprints
  list or the sprint detail page (`POST /:team/sprints/:id/start`,
  `/complete`, `/reopen`; session + CSRF token). The routes answer with a
  redirect and have no JSON branch, so a token or a script cannot drive
  them.
- **Not reachable through the API.** API v2 offers `listSprints`,
  `getSprint`, `createSprint`, `updateSprint` and `deleteSprint` only, and
  the MCP server `list_sprints`, `get_sprint`, `create_sprint` and
  `update_sprint` — there is no lifecycle operation or tool. `status` is
  not a permitted attribute on create or update
  (`Sprints::CreateService::ATTRIBUTES`): a submitted `status` is dropped
  and every created sprint is `planned`.
- **From code, call the lifecycle services.** Never write `status` or the
  `started_at` / `completed_at` stamps directly; only the AASM transitions
  set them.

Rules that always apply:

- **A team may run several active sprints at the same time.** The former
  one-active-sprint-per-team rule (a model validation and the partial unique
  index `index_sprints_one_active_per_team`) was removed by migration
  `20261124000001_drop_sprints_one_active_per_team_index.rb`; do not bring it
  back. Until that migration has run, the database still rejects a second
  active sprint. Code that needs one representative active sprint picks it
  deterministically: the team home sprint-tickets tab
  (`/:team/home/sprint_tickets`) opens on the active sprint with the
  earliest `end_date`, the planning page preselects the first active sprint
  by `start_date`.
- **There is no `active → planned` transition.** An active sprint can only
  be completed or deleted.
- **Lifecycle actions need `update_sprint`** on the team. Built-in roles:
  Maintainer, Developer, Manager and Owner have it, Member and Contractor do not.

### Complete

`Sprints::CompleteService` runs in one transaction:

1. Resolve the rollover target from `rollover_sprint_id`: blank means the
   backlog; any other value must be another planned sprint of the same team
   (otherwise 422, "The selected rollover sprint is invalid").
2. Move the sprint's **unfinished tickets** — tickets that are not deleted
   and whose state phase is neither `resolved` nor `rejected`:
   - into the target sprint through `Sprint#attach_tickets!`, which re-syncs
     their sprint-managed due date to the target's `end_date`;
   - or back to the backlog (`sprint_id = NULL`), keeping their due date.
3. `complete!` sets `status = completed` and `completed_at`, then
   `sprint.finished` is published.

Tickets in a `closed` or `rejected` state stay in the completed sprint and
keep their due date.

A completed sprint is frozen for planning:

- tickets can no longer be assigned to it
  (`Ticket#sprint_assignment_validate`) and it is not a move target
  (`Sprints::MoveTicketsService`);
- it is absent from the planning page and from the sprint switcher on the
  ticket form and the ticket page;
- the show page turns off the inline title, description and plan-date
  editors.

Only the Web UI freezes editing: `updateSprint` (API v2 and MCP) still
accepts title, description and dates for a completed sprint.

### Reopen

`reopen!` sets `status = active` and clears `completed_at`; `started_at`
keeps its original value. Tickets are not moved back — those rolled over at
completion stay in the target sprint or in the backlog, so the reopened
sprint continues with what it still holds. Reopen works while other sprints
are active. No event is published: `EventBus::Registry` has no
`sprint.reopened` key.

## Create, edit, delete

- A new sprint is always `planned`. The New sprint dialog is prefilled by
  `Sprint.build_default`: title `Sprint N` (the first unused number), a start
  the day after the team's latest sprint end (or today, if later), two weeks
  long.
- Editable attributes are `title`, `description`, `start_date`, `end_date`.
  The description is the **sprint goal** — the UI labels it that way (a
  labelled block on the detail page and the list card), and the API and MCP
  describe it as the goal.
  A changed `end_date` re-syncs the sprint-managed due date of every active
  ticket in the sprint (`Sprint#sync_ticket_deadlines!`); clearing it leaves
  the due dates untouched.
- Deleting a sprint (any status, needs `destroy_sprint`) sends its tickets
  back to the backlog; their due dates keep the synced value.

## Pages

| Page | Route | Content |
|------|-------|---------|
| Sprints list | `/:team/home/sprints` | Flyout-menu filter `sub` = all / active / planned / completed, one card per sprint, the New sprint dialog. Cards are ordered active → planned → completed: active and planned by `start_date`, completed by `completed_at` newest first. |
| Team home · Sprint tickets | `/:team/home/sprint_tickets` | Board of one active sprint at a time — the one ending first by default; the Sprint dropdown beside the filter chips lists the team's active sprints and switches the whole board to the chosen one (`sprint_id`; any other id falls back to the default): a progress header with the phase breakdown, then one column per phase, tickets highest priority first. Filter `filter` = all / overdue / unassigned. A ticket the viewer may update (`update_main`) is dragged between the phase columns — see [Phase moves](#phase-moves); moving tickets between sprints stays on the two pages below. With no active sprint it lists the planned sprints with **Start sprint** (needs `update_sprint`) and links to Backlog Planning and the list. |
| Sprint detail | `/:team/sprints/:id` | Header with every lifecycle action visible, progress strip, inline title, description and plan-date editors (a pencil next to the title, the description and the calendar icons enter them; Save / Cancel for the text, a picked date saves at once), the sprint's tickets with a "remove from sprint" row action. |
| Backlog Planning | `/:team/sprints/planning` | Left pane: the backlog — unscheduled tickets in the `not_started` or `progressing` phase that the viewer may read — with search, state and assignee filters (the state filter offers only the unfinished states of the team's state sets, since the backlog never holds the others); a row is the title over a second line of three fixed left-aligned columns — the ident, the state and the assignee; a title or assignee name that does not fit is cut with an ellipsis and opens its tooltip card on hover — only when it is really cut, never for a text that fits. Right pane: one sprint block at a time (selector and status filter) over the team's non-completed sprints. |

Where the lifecycle actions live:

| Status | List card | Detail page | Team home · Sprint tickets |
|--------|-----------|-------------|----------------------------|
| planned | **Start sprint** button in the card footer | **Start sprint** in the header | **Start sprint** next to each planned sprint, while no sprint is running |
| active | Card `...` menu: Backlog Planning, **Complete sprint** (opens the rollover dialog) | **Backlog Planning** and **Complete sprint** in the header | — (phase moves only; the sprint title links to the detail page) |
| completed | Card `...` menu: **Reopen sprint** | **Reopen sprint** in the header | — |

Start, Reopen and Delete ask for confirmation through `turbo_confirm`.
Complete opens the rollover dialog, which lists every planned sprint of the
team plus "back to backlog".

### Moving tickets

`PATCH /:team/sprints/move_tickets` with `ticket_ids` (duplicates dropped,
the first 200 are used) and `sprint_id`: blank moves the tickets to the
backlog,
otherwise the target must be a non-completed sprint of the team (422, "The
target sprint is invalid"). Needs `update_sprint`. The planning page drives
it with drag-and-drop and a row's remove button (JSON request and reply
`{ message, moved }`; the message names a single moved ticket — "Ticket
#IDENT was added to / removed from sprint" — and only counts a batch); a
plain form submission gets a redirect back with a flash. Joining a sprint
syncs the sprint-managed due date and leaving it keeps the synced value —
see [Sprint-managed due date](ticket_system.md#sprint-managed-due-date).

### Phase moves

`PATCH /:team/home/sprint_tickets/:id/phase` moves one ticket of the
selected active sprint to another column. Body: `sprint_id`, `state_id`
(the state the card was rendered with — a stale value answers 409 and the
board reloads), `phase`, and — for the one case that asks first — the
confirmation below (`confirmed`, `confirmed_children`). Needs `read_sprint`
on the team and `update_main` on the ticket; a ticket outside the selected
active sprint answers 404.

The drop sets the ticket's state to the **default state of the target
phase** — the first state the team mapped to it, by `serial` — so the
ticket's phase follows (`Ticket#phase`); the other direction, picking a
state on the ticket page, is the state sync described in
[ticket_system.md](ticket_system.md#state-and-phase-sync). A drop onto the
column the ticket is already in changes nothing, and a drop onto Rejected
rejects at once. Only resolving a ticket with unfinished children asks for
confirmation first — they are resolved with it: a missing confirmation or a
count that no longer matches answers 409.

The reply is Turbo Streams — the card, the progress header and the four
column counts, plus a flash notice ("Ticket #IDENT phase changed from A to
B") — applied by `sprint_board_controller.js`, which first puts the card
back where it came from so the stream can place it.

## API and events

| Capability | Web | API v2 / MCP |
|------------|-----|--------------|
| List, show | ✓ | `listSprints` (`status` = all / active / planned / completed), `getSprint` |
| Create, edit, delete | ✓ | `createSprint`, `updateSprint`, `deleteSprint` |
| start, complete, reopen | ✓ | — Web-only; API v2 and MCP never change a status |

The create and lifecycle services publish through `EventBus.publish`:

| Event | Published by |
|-------|--------------|
| `sprint.created` | `Sprints::CreateService` |
| `sprint.started` | `Sprints::StartService` |
| `sprint.finished` | `Sprints::CompleteService` |

They reach the inbox and team webhooks (payload v1 object `sprint`, see
[webhooks.md](webhooks.md)); the message text lives in
`EventBus::Presenters::SprintPresenter`.

## Tests

| File | Covers |
|------|--------|
| `test/models/sprint_test.rb` | State machine transitions, several active sprints per team, due-date sync |
| `test/integration/team_sprints_crud_test.rb` | Web create / start / update / complete / delete, list and detail actions, start and reopen next to an active sprint |
| `test/integration/sprints/planning_test.rb` | Planning page, move endpoint, complete and reopen |
| `test/integration/api/v2/sprints_test.rb` | API v2 list / show / create / update / delete and the status filter |
| `test/models/ticket_test.rb` | Ticket ↔ sprint assignment rules |
