# Ticket System — Dynamic Table Design

Ticket is the core **dynamic-schema model**. The `tickets` table holds only universal fields (title/description are field-backed via `cf_title`/`cf_description` + same-named accessors); per-type dynamic fields are defined in `ticket_types` → `fields` and stored in `field_values`.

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

## Query Patterns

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

## System TicketField Protection

`TicketField#before_update` blocks changes to `field_key`, `value_type`, `name_i18n_key`, `is_system`, `ticket_field_set_id` (storage identity must stay stable). System fields and system ticket types are otherwise editable and their field records deletable.
`TicketField` destroy is unrestricted, but `TicketTypes::SettingsService` never deletes the structural `cf_title` / `cf_description` fields.
`TicketType#before_destroy` blocks deletion of any `is_system=true` record (system types: editable, never deletable).
