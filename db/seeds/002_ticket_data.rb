# Idempotent seed for all ticket system data.
# Safe to run multiple times: insert on first run, update on subsequent runs.
#
# Usage:
#   rails runner db/seeds/002_ticket_data.rb

now = Time.current

# ---------------------------------------------------------------------------
# TicketPrioritySet — 3 system sets
# 1 = Severity, 2 = P-Level, 3 = Urgency
# ---------------------------------------------------------------------------
PRIORITY_SET_SEED_ROWS = [
  { id: 1, name: nil, name_i18n_key: 'ticket_priority_presets.severity', is_system: true, team_id: nil },
  { id: 2, name: nil, name_i18n_key: 'ticket_priority_presets.p_level',  is_system: true, team_id: nil },
  { id: 3, name: nil, name_i18n_key: 'ticket_priority_presets.urgency',  is_system: true, team_id: nil }
].freeze

TicketPrioritySet.upsert_all(
  PRIORITY_SET_SEED_ROWS.map { |r| r.merge(created_at: now, updated_at: now) },
  unique_by: :id,
  update_only: %i[name name_i18n_key is_system team_id updated_at]
)
puts "==> TicketPrioritySet: upserted #{PRIORITY_SET_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# TicketPriority — 3 sets × 5 levels = 15 rows (id 1-15)
# ticket_priority_set_id 1 = Severity, 2 = P-Level, 3 = Urgency
# ---------------------------------------------------------------------------
PRIORITY_SEED_ROWS = [
  # Severity
  { id: 1,  ticket_priority_set_id: 1, level: 0, name_i18n_key: 'ticket_priorities.none',     color: '#8C92A4', serial: 0 },
  { id: 2,  ticket_priority_set_id: 1, level: 1, name_i18n_key: 'ticket_priorities.trivial',  color: '#4BAF50', serial: 1 },
  { id: 3,  ticket_priority_set_id: 1, level: 2, name_i18n_key: 'ticket_priorities.minor',    color: '#FEBC08', serial: 2 },
  { id: 4,  ticket_priority_set_id: 1, level: 3, name_i18n_key: 'ticket_priorities.major',    color: '#FE7300', serial: 3 },
  { id: 5,  ticket_priority_set_id: 1, level: 4, name_i18n_key: 'ticket_priorities.critical', color: '#EC0019', serial: 4 },
  # P-Level
  { id: 6,  ticket_priority_set_id: 2, level: 0, name_i18n_key: 'ticket_priorities.none', color: '#8C92A4', serial: 0 },
  { id: 7,  ticket_priority_set_id: 2, level: 1, name_i18n_key: 'ticket_priorities.p3',   color: '#4BAF50', serial: 1 },
  { id: 8,  ticket_priority_set_id: 2, level: 2, name_i18n_key: 'ticket_priorities.p2',   color: '#FEBC08', serial: 2 },
  { id: 9,  ticket_priority_set_id: 2, level: 3, name_i18n_key: 'ticket_priorities.p1',   color: '#FE7300', serial: 3 },
  { id: 10, ticket_priority_set_id: 2, level: 4, name_i18n_key: 'ticket_priorities.p0',   color: '#EC0019', serial: 4 },
  # Urgency
  { id: 11, ticket_priority_set_id: 3, level: 0, name_i18n_key: 'ticket_priorities.none',   color: '#8C92A4', serial: 0 },
  { id: 12, ticket_priority_set_id: 3, level: 1, name_i18n_key: 'ticket_priorities.low',    color: '#4BAF50', serial: 1 },
  { id: 13, ticket_priority_set_id: 3, level: 2, name_i18n_key: 'ticket_priorities.medium', color: '#FEBC08', serial: 2 },
  { id: 14, ticket_priority_set_id: 3, level: 3, name_i18n_key: 'ticket_priorities.high',   color: '#FE7300', serial: 3 },
  { id: 15, ticket_priority_set_id: 3, level: 4, name_i18n_key: 'ticket_priorities.urgent', color: '#EC0019', serial: 4 }
].freeze

TicketPriority.upsert_all(
  PRIORITY_SEED_ROWS.map { |r| r.merge(is_system: true, created_at: now, updated_at: now) },
  unique_by: :id,
  update_only: %i[ticket_priority_set_id color serial name_i18n_key updated_at]
)
puts "==> TicketPriority: upserted #{PRIORITY_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# TicketStateSet — 3 system presets
# 1 = Kanban, 2 = Scrum, 3 = Linear
# ---------------------------------------------------------------------------
STATE_SET_SEED_ROWS = [
  { id: 1, name_i18n_key: 'ticket_state_presets.kanban', is_system: true, team_id: nil },
  { id: 2, name_i18n_key: 'ticket_state_presets.scrum',  is_system: true, team_id: nil },
  { id: 3, name_i18n_key: 'ticket_state_presets.linear', is_system: true, team_id: nil }
].freeze

TicketStateSet.upsert_all(
  STATE_SET_SEED_ROWS.map { |r| r.merge(created_at: now, updated_at: now) },
  unique_by: :id,
  update_only: %i[name_i18n_key is_system team_id updated_at]
)
puts "==> TicketStateSet: upserted #{STATE_SET_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# TicketState — 3 sets × varying states = 14 rows (id 1-14)
# ticket_state_set_id 1 = Kanban, 2 = Scrum, 3 = Linear
# ---------------------------------------------------------------------------
STATE_SEED_ROWS = [
  # Kanban (set_id=1)
  { id: 1,  ticket_state_set_id: 1, title_i18n_key: 'ticket_states.todo',        category: 'open',        color: '#8C92A4', icon: 'state-todo',     serial: 1, state_to_any: true  },
  { id: 2,  ticket_state_set_id: 1, title_i18n_key: 'ticket_states.in_progress', category: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2, state_to_any: true  },
  { id: 3,  ticket_state_set_id: 1, title_i18n_key: 'ticket_states.done',        category: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 3, state_to_any: false },
  { id: 4,  ticket_state_set_id: 1, title_i18n_key: 'ticket_states.canceled',    category: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 4, state_to_any: false },
  # Scrum (set_id=2)
  { id: 5,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.backlog',     category: 'open',        color: '#8C92A4', icon: 'state-backlog',  serial: 1, state_to_any: true  },
  { id: 6,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.in_sprint',   category: 'progressing', color: '#4B9CF5', icon: 'state-sprint',   serial: 2, state_to_any: true  },
  { id: 7,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.in_review',   category: 'progressing', color: '#FEBC08', icon: 'state-review',   serial: 3, state_to_any: true  },
  { id: 8,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.done',        category: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 4, state_to_any: false },
  { id: 9,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.canceled',    category: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 5, state_to_any: false },
  # Linear (set_id=3)
  { id: 10, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.backlog',     category: 'open',        color: '#8C92A4', icon: 'state-backlog',  serial: 1, state_to_any: true  },
  { id: 11, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.in_progress', category: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2, state_to_any: true  },
  { id: 12, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.in_review',   category: 'progressing', color: '#FEBC08', icon: 'state-review',   serial: 3, state_to_any: true  },
  { id: 13, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.done',        category: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 4, state_to_any: false },
  { id: 14, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.canceled',    category: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 5, state_to_any: false }
].freeze

TicketState.upsert_all(
  STATE_SEED_ROWS.map { |r| r.merge(is_system: true, title: nil, created_at: now, updated_at: now) },
  unique_by: :id,
  update_only: %i[ticket_state_set_id color icon serial title_i18n_key category state_to_any updated_at]
)
puts "==> TicketState: upserted #{STATE_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# TicketFieldSet — 6 system rows (id 1-6)
# All default to state_set_id=1 (Kanban) and priority_set_id=1 (Severity)
# id 6 = repo_issue: visible=false, not shown in team ticket creation UI
# ---------------------------------------------------------------------------
FIELD_SET_SEED_ROWS = [
  { id: 1, ticket_type: 'task',       name_i18n_key: 'ticket_categories.task',       color: '#4B9CF5', icon: 'category-task',     serial: 1, visible: true,  ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 2, ticket_type: 'bug',        name_i18n_key: 'ticket_categories.bug',        color: '#EC0019', icon: 'category-bug',      serial: 2, visible: true,  ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 3, ticket_type: 'feature',    name_i18n_key: 'ticket_categories.feature',    color: '#4BAF50', icon: 'category-feature',  serial: 3, visible: true,  ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 4, ticket_type: 'question',   name_i18n_key: 'ticket_categories.question',   color: '#FEBC08', icon: 'category-question', serial: 4, visible: true,  ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 5, ticket_type: 'chore',      name_i18n_key: 'ticket_categories.chore',      color: '#8C92A4', icon: 'category-chore',    serial: 5, visible: true,  ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 6, ticket_type: 'repo_issue', name_i18n_key: 'ticket_categories.repo_issue', color: '#6554C0', icon: 'category-issue',    serial: 6, visible: false, ticket_state_set_id: 1, ticket_priority_set_id: 1 }
].freeze

TicketFieldSet.upsert_all(
  FIELD_SET_SEED_ROWS.map { |r|
    r.merge(is_system: true, team_id: nil, name: nil, created_at: now, updated_at: now)
  },
  unique_by: :id,
  update_only: %i[ticket_type color icon serial name_i18n_key visible ticket_state_set_id ticket_priority_set_id updated_at]
)
puts "==> TicketFieldSet: upserted #{FIELD_SET_SEED_ROWS.size} system rows"

# ---------------------------------------------------------------------------
# TicketField — system fields, one row per (field_set_id, field_key) combination
# Replaces the old TicketField + FieldCategoryRef two-table design.
# field_set_id: 1=task, 2=bug, 3=feature, 4=question, 5=chore, 6=repo_issue
# ---------------------------------------------------------------------------
FIELD_SEED_ROWS = [
  # Task (field_set_id=1): cf_deadline, cf_started_at, cf_finished_at, cf_plan_started_at, cf_effort_point, cf_weights, cf_sprint, cf_version, cf_top_level
  { ticket_field_set_id: 1, field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort:  1 },
  { ticket_field_set_id: 1, field_key: 'cf_started_at',      value_type: 'datetime', name_i18n_key: 'fields.started_at',      sort:  2 },
  { ticket_field_set_id: 1, field_key: 'cf_finished_at',     value_type: 'datetime', name_i18n_key: 'fields.finished_at',     sort:  3 },
  { ticket_field_set_id: 1, field_key: 'cf_plan_started_at', value_type: 'datetime', name_i18n_key: 'fields.plan_started_at', sort:  4 },
  { ticket_field_set_id: 1, field_key: 'cf_effort_point',    value_type: 'number',   name_i18n_key: 'fields.effort_point',    sort:  5 },
  { ticket_field_set_id: 1, field_key: 'cf_weights',         value_type: 'number',   name_i18n_key: 'fields.weights',         sort:  6 },
  { ticket_field_set_id: 1, field_key: 'cf_sprint',          value_type: 'relation', name_i18n_key: 'fields.sprint',          sort:  7 },
  { ticket_field_set_id: 1, field_key: 'cf_version',         value_type: 'relation', name_i18n_key: 'fields.version',         sort:  8 },
  { ticket_field_set_id: 1, field_key: 'cf_top_level',       value_type: 'boolean',  name_i18n_key: 'fields.top_level',       sort:  9 },
  # Bug (field_set_id=2): cf_deadline, cf_started_at, cf_finished_at, cf_branch, cf_security_hole, cf_sprint, cf_version, cf_environment, cf_steps_to_repro
  { ticket_field_set_id: 2, field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort:  1 },
  { ticket_field_set_id: 2, field_key: 'cf_started_at',      value_type: 'datetime', name_i18n_key: 'fields.started_at',      sort:  2 },
  { ticket_field_set_id: 2, field_key: 'cf_finished_at',     value_type: 'datetime', name_i18n_key: 'fields.finished_at',     sort:  3 },
  { ticket_field_set_id: 2, field_key: 'cf_branch',          value_type: 'text',     name_i18n_key: 'fields.branch',          sort:  4 },
  { ticket_field_set_id: 2, field_key: 'cf_security_hole',   value_type: 'boolean',  name_i18n_key: 'fields.security_hole',   sort:  5 },
  { ticket_field_set_id: 2, field_key: 'cf_sprint',          value_type: 'relation', name_i18n_key: 'fields.sprint',          sort:  6 },
  { ticket_field_set_id: 2, field_key: 'cf_version',         value_type: 'relation', name_i18n_key: 'fields.version',         sort:  7 },
  { ticket_field_set_id: 2, field_key: 'cf_environment',     value_type: 'text',     name_i18n_key: 'fields.environment',     sort:  9 },
  { ticket_field_set_id: 2, field_key: 'cf_steps_to_repro',  value_type: 'textarea', name_i18n_key: 'fields.steps_to_repro',  sort: 10 },
  # Feature (field_set_id=3): cf_deadline, cf_started_at, cf_finished_at, cf_plan_started_at, cf_effort_point, cf_branch, cf_sprint, cf_version
  { ticket_field_set_id: 3, field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort:  1 },
  { ticket_field_set_id: 3, field_key: 'cf_started_at',      value_type: 'datetime', name_i18n_key: 'fields.started_at',      sort:  2 },
  { ticket_field_set_id: 3, field_key: 'cf_finished_at',     value_type: 'datetime', name_i18n_key: 'fields.finished_at',     sort:  3 },
  { ticket_field_set_id: 3, field_key: 'cf_plan_started_at', value_type: 'datetime', name_i18n_key: 'fields.plan_started_at', sort:  4 },
  { ticket_field_set_id: 3, field_key: 'cf_effort_point',    value_type: 'number',   name_i18n_key: 'fields.effort_point',    sort:  5 },
  { ticket_field_set_id: 3, field_key: 'cf_branch',          value_type: 'text',     name_i18n_key: 'fields.branch',          sort:  6 },
  { ticket_field_set_id: 3, field_key: 'cf_sprint',          value_type: 'relation', name_i18n_key: 'fields.sprint',          sort:  7 },
  { ticket_field_set_id: 3, field_key: 'cf_version',         value_type: 'relation', name_i18n_key: 'fields.version',         sort:  8 },
  # Question (field_set_id=4): cf_deadline, cf_environment, cf_steps_to_repro
  { ticket_field_set_id: 4, field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort:  1 },
  { ticket_field_set_id: 4, field_key: 'cf_environment',     value_type: 'text',     name_i18n_key: 'fields.environment',     sort:  2 },
  { ticket_field_set_id: 4, field_key: 'cf_steps_to_repro',  value_type: 'textarea', name_i18n_key: 'fields.steps_to_repro',  sort:  3 },
  # Chore (field_set_id=5): cf_deadline, cf_started_at, cf_finished_at
  { ticket_field_set_id: 5, field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort:  1 },
  { ticket_field_set_id: 5, field_key: 'cf_started_at',      value_type: 'datetime', name_i18n_key: 'fields.started_at',      sort:  2 },
  { ticket_field_set_id: 5, field_key: 'cf_finished_at',     value_type: 'datetime', name_i18n_key: 'fields.finished_at',     sort:  3 },
  # RepoIssue (field_set_id=6): cf_deadline, cf_branch, cf_security_hole, cf_version, cf_environment, cf_steps_to_repro
  { ticket_field_set_id: 6, field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort:  1 },
  { ticket_field_set_id: 6, field_key: 'cf_branch',          value_type: 'text',     name_i18n_key: 'fields.branch',          sort:  2 },
  { ticket_field_set_id: 6, field_key: 'cf_security_hole',   value_type: 'boolean',  name_i18n_key: 'fields.security_hole',   sort:  3 },
  { ticket_field_set_id: 6, field_key: 'cf_version',         value_type: 'relation', name_i18n_key: 'fields.version',         sort:  4 },
  { ticket_field_set_id: 6, field_key: 'cf_environment',     value_type: 'text',     name_i18n_key: 'fields.environment',     sort:  5 },
  { ticket_field_set_id: 6, field_key: 'cf_steps_to_repro',  value_type: 'textarea', name_i18n_key: 'fields.steps_to_repro',  sort:  6 }
].freeze

TicketField.upsert_all(
  FIELD_SEED_ROWS.map { |r|
    r.merge(
      is_system:     true,
      is_hidden:     false,
      is_required:   false,
      display_width: 120,
      created_at:    now,
      updated_at:    now
    )
  },
  unique_by: [:ticket_field_set_id, :field_key],
  update_only: %i[name_i18n_key value_type is_required sort updated_at]
)
puts "==> TicketField: upserted #{FIELD_SEED_ROWS.size} system rows"
