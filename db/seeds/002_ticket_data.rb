# Idempotent seed for all ticket system data.
# Safe to run multiple times: insert on first run, update on subsequent runs.
#
# Usage:
#   rails runner db/seeds/ticket_data.rb

now = Time.current

# ---------------------------------------------------------------------------
# TicketPrioritySet — 3 system sets
# 1 = Severity, 2 = P-Level, 3 = Urgency
# ---------------------------------------------------------------------------
PRIORITY_SET_SEED_ROWS = [
  { id: 1, name: nil, name_i18n_key: 'ticket_priority_presets.severity', is_system: true, team_id: nil, serial: 1 },
  { id: 2, name: nil, name_i18n_key: 'ticket_priority_presets.p_level',  is_system: true, team_id: nil, serial: 2 },
  { id: 3, name: nil, name_i18n_key: 'ticket_priority_presets.urgency',  is_system: true, team_id: nil, serial: 3 }
].freeze

TicketPrioritySet.upsert_all(
  PRIORITY_SET_SEED_ROWS.map { |r| r.merge(created_at: now, updated_at: now) },
  unique_by: :id,
  update_only: %i[name name_i18n_key is_system team_id serial updated_at]
)
puts "==> TicketPrioritySet: upserted #{PRIORITY_SET_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# TicketPriority — 3 sets × 5 levels = 15 rows (id 1-15)
# ticket_priority_set_id 1 = Severity, 2 = P-Level, 3 = Urgency
# ---------------------------------------------------------------------------
PRIORITY_SEED_ROWS = [
  # Severity
  { id: 1,  ticket_priority_set_id: 1, level: 0, name_i18n_key: 'ticket_priorities.none',     color: '#8C92A4', icon: 'priority-none',     serial: 0 },
  { id: 2,  ticket_priority_set_id: 1, level: 1, name_i18n_key: 'ticket_priorities.trivial',  color: '#4BAF50', icon: 'priority-trivial',  serial: 1 },
  { id: 3,  ticket_priority_set_id: 1, level: 2, name_i18n_key: 'ticket_priorities.minor',    color: '#FEBC08', icon: 'priority-minor',    serial: 2 },
  { id: 4,  ticket_priority_set_id: 1, level: 3, name_i18n_key: 'ticket_priorities.major',    color: '#FE7300', icon: 'priority-major',    serial: 3 },
  { id: 5,  ticket_priority_set_id: 1, level: 4, name_i18n_key: 'ticket_priorities.critical', color: '#EC0019', icon: 'priority-critical', serial: 4 },
  # P-Level
  { id: 6,  ticket_priority_set_id: 2, level: 0, name_i18n_key: 'ticket_priorities.none', color: '#8C92A4', icon: 'priority-none', serial: 0 },
  { id: 7,  ticket_priority_set_id: 2, level: 1, name_i18n_key: 'ticket_priorities.p3',   color: '#4BAF50', icon: 'priority-p3',   serial: 1 },
  { id: 8,  ticket_priority_set_id: 2, level: 2, name_i18n_key: 'ticket_priorities.p2',   color: '#FEBC08', icon: 'priority-p2',   serial: 2 },
  { id: 9,  ticket_priority_set_id: 2, level: 3, name_i18n_key: 'ticket_priorities.p1',   color: '#FE7300', icon: 'priority-p1',   serial: 3 },
  { id: 10, ticket_priority_set_id: 2, level: 4, name_i18n_key: 'ticket_priorities.p0',   color: '#EC0019', icon: 'priority-p0',   serial: 4 },
  # Urgency
  { id: 11, ticket_priority_set_id: 3, level: 0, name_i18n_key: 'ticket_priorities.none',   color: '#8C92A4', icon: 'priority-none',   serial: 0 },
  { id: 12, ticket_priority_set_id: 3, level: 1, name_i18n_key: 'ticket_priorities.low',    color: '#4BAF50', icon: 'priority-low',    serial: 1 },
  { id: 13, ticket_priority_set_id: 3, level: 2, name_i18n_key: 'ticket_priorities.medium', color: '#FEBC08', icon: 'priority-medium', serial: 2 },
  { id: 14, ticket_priority_set_id: 3, level: 3, name_i18n_key: 'ticket_priorities.high',   color: '#FE7300', icon: 'priority-high',   serial: 3 },
  { id: 15, ticket_priority_set_id: 3, level: 4, name_i18n_key: 'ticket_priorities.urgent', color: '#EC0019', icon: 'priority-urgent', serial: 4 }
].freeze

TicketPriority.upsert_all(
  PRIORITY_SEED_ROWS.map { |r| r.merge(is_system: true, created_at: now, updated_at: now) },
  unique_by: :id,
  update_only: %i[ticket_priority_set_id color icon serial name_i18n_key updated_at]
)
puts "==> TicketPriority: upserted #{PRIORITY_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# TicketState — 3 presets (Kanban/Scrum/Linear) = 14 rows (id 1-14)
# preset 1 = Kanban, preset 2 = Scrum, preset 3 = Linear
# ---------------------------------------------------------------------------
STATE_SEED_ROWS = [
  # preset 1 — Kanban
  { id: 1,  preset: 1, title_i18n_key: 'ticket_states.todo',        category: 'open',        color: '#8C92A4', icon: 'state-todo',     serial: 1 },
  { id: 2,  preset: 1, title_i18n_key: 'ticket_states.in_progress', category: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2 },
  { id: 3,  preset: 1, title_i18n_key: 'ticket_states.done',        category: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 3 },
  { id: 4,  preset: 1, title_i18n_key: 'ticket_states.canceled',    category: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 4 },
  # preset 2 — Scrum
  { id: 5,  preset: 2, title_i18n_key: 'ticket_states.backlog',     category: 'open',        color: '#8C92A4', icon: 'state-backlog',  serial: 1 },
  { id: 6,  preset: 2, title_i18n_key: 'ticket_states.in_sprint',   category: 'progressing', color: '#4B9CF5', icon: 'state-sprint',   serial: 2 },
  { id: 7,  preset: 2, title_i18n_key: 'ticket_states.in_review',   category: 'progressing', color: '#FEBC08', icon: 'state-review',   serial: 3 },
  { id: 8,  preset: 2, title_i18n_key: 'ticket_states.done',        category: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 4 },
  { id: 9,  preset: 2, title_i18n_key: 'ticket_states.canceled',    category: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 5 },
  # preset 3 — Linear
  { id: 10, preset: 3, title_i18n_key: 'ticket_states.backlog',     category: 'open',        color: '#8C92A4', icon: 'state-backlog',  serial: 1 },
  { id: 11, preset: 3, title_i18n_key: 'ticket_states.in_progress', category: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2 },
  { id: 12, preset: 3, title_i18n_key: 'ticket_states.in_review',   category: 'progressing', color: '#FEBC08', icon: 'state-review',   serial: 3 },
  { id: 13, preset: 3, title_i18n_key: 'ticket_states.done',        category: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 4 },
  { id: 14, preset: 3, title_i18n_key: 'ticket_states.canceled',    category: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 5 }
].freeze

TicketState.upsert_all(
  STATE_SEED_ROWS.map { |r| r.merge(is_system: true, team_id: nil, title: nil, created_at: now, updated_at: now) },
  unique_by: :id,
  update_only: %i[color icon serial title_i18n_key category updated_at]
)
puts "==> TicketState: upserted #{STATE_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# TicketCategory — 6 system rows (id 1-6)
# id 6 = RepoIssue: visible=false, not shown in team ticket creation UI
# ---------------------------------------------------------------------------
CATEGORY_SEED_ROWS = [
  { id: 1, name_i18n_key: 'ticket_categories.task',       color: '#4B9CF5', icon: 'category-task',     serial: 1, visible: true  },
  { id: 2, name_i18n_key: 'ticket_categories.bug',        color: '#EC0019', icon: 'category-bug',      serial: 2, visible: true  },
  { id: 3, name_i18n_key: 'ticket_categories.feature',    color: '#4BAF50', icon: 'category-feature',  serial: 3, visible: true  },
  { id: 4, name_i18n_key: 'ticket_categories.question',   color: '#FEBC08', icon: 'category-question', serial: 4, visible: true  },
  { id: 5, name_i18n_key: 'ticket_categories.chore',      color: '#8C92A4', icon: 'category-chore',    serial: 5, visible: true  },
  { id: 6, name_i18n_key: 'ticket_categories.repo_issue', color: '#6554C0', icon: 'category-issue',    serial: 6, visible: false }
].freeze

TicketCategory.upsert_all(
  CATEGORY_SEED_ROWS.map { |r|
    r.merge(preset: TicketCategory::SYSTEM_PRESET, is_system: true, team_id: nil, name: nil, created_at: now, updated_at: now)
  },
  unique_by: :id,
  update_only: %i[color icon serial name_i18n_key visible updated_at]
)
puts "==> TicketCategory: upserted #{CATEGORY_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# Field — 14 system fields (id 1-14)
# ---------------------------------------------------------------------------
FIELD_SEED_ROWS = [
  { id:  1, field_key: "cf_deadline",        value_type: "datetime", name_i18n_key: "fields.deadline",        is_required: false },
  { id:  2, field_key: "cf_started_at",      value_type: "datetime", name_i18n_key: "fields.started_at",      is_required: false },
  { id:  3, field_key: "cf_finished_at",     value_type: "datetime", name_i18n_key: "fields.finished_at",     is_required: false },
  { id:  4, field_key: "cf_plan_started_at", value_type: "datetime", name_i18n_key: "fields.plan_started_at", is_required: false },
  { id:  5, field_key: "cf_effort_point",    value_type: "number",   name_i18n_key: "fields.effort_point",    is_required: false },
  { id:  6, field_key: "cf_weights",         value_type: "number",   name_i18n_key: "fields.weights",         is_required: false },
  { id:  7, field_key: "cf_branch",          value_type: "text",     name_i18n_key: "fields.branch",          is_required: false },
  { id:  8, field_key: "cf_security_hole",   value_type: "boolean",  name_i18n_key: "fields.security_hole",   is_required: false },
  { id: 10, field_key: "cf_sprint",          value_type: "relation", name_i18n_key: "fields.sprint",          is_required: false },
  { id: 11, field_key: "cf_version",         value_type: "relation", name_i18n_key: "fields.version",         is_required: false },
  { id: 12, field_key: "cf_top_level",       value_type: "boolean",  name_i18n_key: "fields.top_level",       is_required: false },
  { id: 13, field_key: "cf_environment",     value_type: "text",     name_i18n_key: "fields.environment",     is_required: false },
  { id: 14, field_key: "cf_steps_to_repro",  value_type: "textarea", name_i18n_key: "fields.steps_to_repro",  is_required: false }
].freeze

Field.upsert_all(
  FIELD_SEED_ROWS.map { |r|
    r.merge(is_system: true, team_id: nil, is_hidden: false, sort: r[:id], display_width: 120, created_at: now, updated_at: now)
  },
  unique_by: :id,
  update_only: %i[name_i18n_key value_type is_required updated_at]
)
puts "==> Field: upserted #{FIELD_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# FieldCategoryRef — 38 system bindings
# ticket_category_id: 1=task, 2=bug, 3=feature, 4=question, 5=chore, 6=repo_issue
# ---------------------------------------------------------------------------
FIELD_CATEGORY_REF_SEEDS = [
  # Task (1): 10 fields
  { field_id:  1, ticket_category_id: 1, serial:  1, is_system: true },
  { field_id:  2, ticket_category_id: 1, serial:  2, is_system: true },
  { field_id:  3, ticket_category_id: 1, serial:  3, is_system: true },
  { field_id:  4, ticket_category_id: 1, serial:  4, is_system: true },
  { field_id:  5, ticket_category_id: 1, serial:  5, is_system: true },
  { field_id:  6, ticket_category_id: 1, serial:  6, is_system: true },
  { field_id: 10, ticket_category_id: 1, serial:  7, is_system: true },
  { field_id: 11, ticket_category_id: 1, serial:  8, is_system: true },
  { field_id: 12, ticket_category_id: 1, serial:  9, is_system: true },
  # Bug (2): 10 fields
  { field_id:  1, ticket_category_id: 2, serial:  1, is_system: true },
  { field_id:  2, ticket_category_id: 2, serial:  2, is_system: true },
  { field_id:  3, ticket_category_id: 2, serial:  3, is_system: true },
  { field_id:  7, ticket_category_id: 2, serial:  4, is_system: true },
  { field_id:  8, ticket_category_id: 2, serial:  5, is_system: true },
  { field_id: 10, ticket_category_id: 2, serial:  6, is_system: true },
  { field_id: 11, ticket_category_id: 2, serial:  7, is_system: true },
  { field_id: 13, ticket_category_id: 2, serial:  9, is_system: true },
  { field_id: 14, ticket_category_id: 2, serial: 10, is_system: true },
  # Feature (3): 9 fields
  { field_id:  1, ticket_category_id: 3, serial:  1, is_system: true },
  { field_id:  2, ticket_category_id: 3, serial:  2, is_system: true },
  { field_id:  3, ticket_category_id: 3, serial:  3, is_system: true },
  { field_id:  4, ticket_category_id: 3, serial:  4, is_system: true },
  { field_id:  5, ticket_category_id: 3, serial:  5, is_system: true },
  { field_id:  7, ticket_category_id: 3, serial:  6, is_system: true },
  { field_id: 10, ticket_category_id: 3, serial:  7, is_system: true },
  { field_id: 11, ticket_category_id: 3, serial:  8, is_system: true },
  # Question (4): 3 fields
  { field_id:  1, ticket_category_id: 4, serial:  1, is_system: true },
  { field_id: 13, ticket_category_id: 4, serial:  2, is_system: true },
  { field_id: 14, ticket_category_id: 4, serial:  3, is_system: true },
  # Chore (5): 3 fields
  { field_id:  1, ticket_category_id: 5, serial:  1, is_system: true },
  { field_id:  2, ticket_category_id: 5, serial:  2, is_system: true },
  { field_id:  3, ticket_category_id: 5, serial:  3, is_system: true },
  # RepoIssue (6): 6 fields
  { field_id:  1, ticket_category_id: 6, serial:  1, is_system: true },
  { field_id:  7, ticket_category_id: 6, serial:  2, is_system: true },
  { field_id:  8, ticket_category_id: 6, serial:  3, is_system: true },
  { field_id: 11, ticket_category_id: 6, serial:  4, is_system: true },
  { field_id: 13, ticket_category_id: 6, serial:  5, is_system: true },
  { field_id: 14, ticket_category_id: 6, serial:  6, is_system: true }
].freeze

FieldCategoryRef.upsert_all(
  FIELD_CATEGORY_REF_SEEDS.map { |r| r.merge(team_id: nil, created_at: now, updated_at: now) },
  unique_by: [ :ticket_category_id, :field_id ],
  update_only: %i[serial is_system updated_at]
)
puts "==> FieldCategoryRef: upserted #{FIELD_CATEGORY_REF_SEEDS.size} system rows"

# ---------------------------------------------------------------------------
# CategoryStateRef — 25 system bindings (Kanban preset=1, states 1-4)
# ---------------------------------------------------------------------------
CATEGORY_STATE_REF_SEEDS = [
  # Task (1): all 4 Kanban states
  { ticket_category_id: 1, ticket_state_id: 1, state_category: "open",        state_to_any: true,  serial: 1 },
  { ticket_category_id: 1, ticket_state_id: 2, state_category: "progressing", state_to_any: true,  serial: 2 },
  { ticket_category_id: 1, ticket_state_id: 3, state_category: "closed",      state_to_any: false, serial: 3 },
  { ticket_category_id: 1, ticket_state_id: 4, state_category: "rejected",    state_to_any: false, serial: 4 },
  # Bug (2): all 4
  { ticket_category_id: 2, ticket_state_id: 1, state_category: "open",        state_to_any: true,  serial: 1 },
  { ticket_category_id: 2, ticket_state_id: 2, state_category: "progressing", state_to_any: true,  serial: 2 },
  { ticket_category_id: 2, ticket_state_id: 3, state_category: "closed",      state_to_any: false, serial: 3 },
  { ticket_category_id: 2, ticket_state_id: 4, state_category: "rejected",    state_to_any: false, serial: 4 },
  # Feature (3): all 4
  { ticket_category_id: 3, ticket_state_id: 1, state_category: "open",        state_to_any: true,  serial: 1 },
  { ticket_category_id: 3, ticket_state_id: 2, state_category: "progressing", state_to_any: true,  serial: 2 },
  { ticket_category_id: 3, ticket_state_id: 3, state_category: "closed",      state_to_any: false, serial: 3 },
  { ticket_category_id: 3, ticket_state_id: 4, state_category: "rejected",    state_to_any: false, serial: 4 },
  # Question (4)
  { ticket_category_id: 4, ticket_state_id: 1, state_category: "open",        state_to_any: true,  serial: 1 },
  { ticket_category_id: 4, ticket_state_id: 2, state_category: "progressing", state_to_any: true,  serial: 2 },
  { ticket_category_id: 4, ticket_state_id: 3, state_category: "closed",      state_to_any: false, serial: 3 },
  { ticket_category_id: 4, ticket_state_id: 4, state_category: "rejected",    state_to_any: false, serial: 4 },
  # Chore (5)
  { ticket_category_id: 5, ticket_state_id: 1, state_category: "open",        state_to_any: true,  serial: 1 },
  { ticket_category_id: 5, ticket_state_id: 2, state_category: "progressing", state_to_any: true,  serial: 2 },
  { ticket_category_id: 5, ticket_state_id: 3, state_category: "closed",      state_to_any: false, serial: 3 },
  { ticket_category_id: 5, ticket_state_id: 4, state_category: "rejected",    state_to_any: false, serial: 4 },
  # RepoIssue (6): all 4 Kanban states
  { ticket_category_id: 6, ticket_state_id: 1, state_category: "open",        state_to_any: true,  serial: 1 },
  { ticket_category_id: 6, ticket_state_id: 2, state_category: "progressing", state_to_any: true,  serial: 2 },
  { ticket_category_id: 6, ticket_state_id: 3, state_category: "closed",      state_to_any: false, serial: 3 },
  { ticket_category_id: 6, ticket_state_id: 4, state_category: "rejected",    state_to_any: false, serial: 4 }
].freeze

CategoryStateRef.upsert_all(
  CATEGORY_STATE_REF_SEEDS.map { |r| r.merge(is_system: true, created_at: now, updated_at: now) },
  unique_by: [ :ticket_category_id, :ticket_state_id ],
  update_only: %i[state_category state_to_any serial is_system updated_at]
)
puts "==> CategoryStateRef: upserted #{CATEGORY_STATE_REF_SEEDS.size} system rows"
