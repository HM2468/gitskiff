# Idempotent seed for all ticket system data.
#
# Every run makes the *global* system rows (team_id: nil, is_system: true)
# for each table match this file's SEED_ROWS: rows in SEED_ROWS are upserted
# by their fixed ids (inserted when missing, updated in place otherwise), and
# global rows no longer listed here are deleted.
# This never touches:
#   - team-owned custom rows (is_system: false), or
#   - per-team system copies (team_id present, is_system: true)
# Both are created by application code via ActiveRecord (auto-increment ids),
# never by this script.
#
# delete_all / upsert_all issue raw SQL and bypass AR callbacks, so the
# `guard_system` hooks that protect system rows from being edited/destroyed
# by application code do not get in the way of this script.
#
# Safety: before deleting a stale global row, this script checks whether it
# is still referenced by live data (tickets.priority_id / tickets.state_id /
# ticket_field_values.field_id are NOT enforced by a database foreign key,
# so Postgres will not stop a delete that orphans them). If a reference is
# found, the whole run aborts with an error instead of silently corrupting
# data — that situation needs a real migration, not a seed script.
#
# Usage:
#   rails runner db/seeds/002_ticket_data.rb

def assert_no_live_references!(model, ids, description, sql)
  return if ids.empty?

  count = ActiveRecord::Base.connection.select_value(
    ActiveRecord::Base.sanitize_sql_array([ sql, ids ])
  ).to_i
  return if count.zero?

  raise "#{model.name}: #{count} #{description} still reference system rows #{ids.inspect} " \
        'that this seed run would delete — resolve that data (e.g. via a migration) before re-running this seed.'
end

def delete_global_system_rows!(model, ids)
  model.where(id: ids).delete_all
end

# upsert_all fills created_at on insert only and refreshes updated_at.
def seed_global_system_rows!(model, seed_rows, extra_attrs: {})
  model.upsert_all(seed_rows.map { |row| row.merge(extra_attrs) }, unique_by: :id)
  puts "==> #{model.name}: upserted #{seed_rows.size} system rows"
end

# ---------------------------------------------------------------------------
# TicketPrioritySet — 4 system sets
# 1 = Severity, 2 = P-Level, 3 = Urgency (team presets),
# 4 = repo_issue (hidden: only the global repo_issue type uses it)
# ---------------------------------------------------------------------------
PRIORITY_SET_SEED_ROWS = [
  { id: 1, name: nil, name_i18n_key: 'ticket_priority_presets.severity', is_system: true, team_id: nil },
  { id: 2, name: nil, name_i18n_key: 'ticket_priority_presets.p_level',  is_system: true, team_id: nil },
  { id: 3, name: nil, name_i18n_key: 'ticket_priority_presets.urgency',  is_system: true, team_id: nil },
  { id: 4, name: nil, name_i18n_key: 'ticket_priority_presets.repo_issue', is_system: true, team_id: nil }
].freeze

# ---------------------------------------------------------------------------
# TicketPriority — 4 sets × 5 levels = 20 rows (id 1-20)
# ticket_priority_set_id 1 = Severity, 2 = P-Level, 3 = Urgency, 4 = repo_issue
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
  { id: 15, ticket_priority_set_id: 3, level: 4, name_i18n_key: 'ticket_priorities.urgent', color: '#EC0019', serial: 4 },
  # repo_issue (set_id=4)
  { id: 16, ticket_priority_set_id: 4, level: 0, name_i18n_key: 'ticket_priorities.none',   color: '#8C92A4', serial: 0 },
  { id: 17, ticket_priority_set_id: 4, level: 1, name_i18n_key: 'ticket_priorities.low',    color: '#4BAF50', serial: 1 },
  { id: 18, ticket_priority_set_id: 4, level: 2, name_i18n_key: 'ticket_priorities.medium', color: '#FEBC08', serial: 2 },
  { id: 19, ticket_priority_set_id: 4, level: 3, name_i18n_key: 'ticket_priorities.high',   color: '#FE7300', serial: 3 },
  { id: 20, ticket_priority_set_id: 4, level: 4, name_i18n_key: 'ticket_priorities.urgent', color: '#EC0019', serial: 4 }
].freeze

# ---------------------------------------------------------------------------
# TicketStateSet — 3 system presets + 1 hidden set
# 1 = Kanban, 2 = Scrum, 3 = Linear (team presets),
# 4 = repo_issue (hidden: only the global repo_issue type uses it)
# ---------------------------------------------------------------------------
STATE_SET_SEED_ROWS = [
  { id: 1, name_i18n_key: 'ticket_state_presets.kanban', is_system: true, team_id: nil },
  { id: 2, name_i18n_key: 'ticket_state_presets.scrum',  is_system: true, team_id: nil },
  { id: 3, name_i18n_key: 'ticket_state_presets.linear', is_system: true, team_id: nil },
  { id: 4, name_i18n_key: 'ticket_state_presets.repo_issue', is_system: true, team_id: nil }
].freeze

# ---------------------------------------------------------------------------
# TicketState — 4 sets × varying states = 18 rows (id 1-18)
# ticket_state_set_id 1 = Kanban, 2 = Scrum, 3 = Linear, 4 = repo_issue
# ---------------------------------------------------------------------------
STATE_SEED_ROWS = [
  # Kanban (set_id=1)
  { id: 1,  ticket_state_set_id: 1, title_i18n_key: 'ticket_states.todo',        phase: 'open',        color: '#8C92A4', icon: 'state-todo',     serial: 1, state_to_any: true  },
  { id: 2,  ticket_state_set_id: 1, title_i18n_key: 'ticket_states.in_progress', phase: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2, state_to_any: true  },
  { id: 3,  ticket_state_set_id: 1, title_i18n_key: 'ticket_states.done',        phase: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 3, state_to_any: false },
  { id: 4,  ticket_state_set_id: 1, title_i18n_key: 'ticket_states.canceled',    phase: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 4, state_to_any: false },
  # Scrum (set_id=2)
  { id: 5,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.backlog',     phase: 'open',        color: '#8C92A4', icon: 'state-backlog',  serial: 1, state_to_any: true  },
  { id: 6,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.in_sprint',   phase: 'progressing', color: '#4B9CF5', icon: 'state-sprint',   serial: 2, state_to_any: true  },
  { id: 7,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.in_review',   phase: 'progressing', color: '#FEBC08', icon: 'state-review',   serial: 3, state_to_any: true  },
  { id: 8,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.done',        phase: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 4, state_to_any: false },
  { id: 9,  ticket_state_set_id: 2, title_i18n_key: 'ticket_states.canceled',    phase: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 5, state_to_any: false },
  # Linear (set_id=3)
  { id: 10, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.backlog',     phase: 'open',        color: '#8C92A4', icon: 'state-backlog',  serial: 1, state_to_any: true  },
  { id: 11, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.in_progress', phase: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2, state_to_any: true  },
  { id: 12, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.in_review',   phase: 'progressing', color: '#FEBC08', icon: 'state-review',   serial: 3, state_to_any: true  },
  { id: 13, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.done',        phase: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 4, state_to_any: false },
  { id: 14, ticket_state_set_id: 3, title_i18n_key: 'ticket_states.canceled',    phase: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 5, state_to_any: false },
  # repo_issue (set_id=4)
  { id: 15, ticket_state_set_id: 4, title_i18n_key: 'ticket_states.open',        phase: 'open',        color: '#8C92A4', icon: 'state-todo',     serial: 1, state_to_any: true  },
  { id: 16, ticket_state_set_id: 4, title_i18n_key: 'ticket_states.in_progress', phase: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2, state_to_any: true  },
  { id: 17, ticket_state_set_id: 4, title_i18n_key: 'ticket_states.closed',      phase: 'closed',      color: '#4BAF50', icon: 'state-done',     serial: 3, state_to_any: false },
  { id: 18, ticket_state_set_id: 4, title_i18n_key: 'ticket_states.not_planned', phase: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 4, state_to_any: false }
].freeze

# ---------------------------------------------------------------------------
# TicketType — 6 system rows (id 1-6)
# Team types default to state_set_id=1 (Kanban) and priority_set_id=1 (Severity).
# repo_issue is pinned to the hidden sets 4 / 4 and backs personal-repo issues only (team repos use the team's
# `issue` type): invisible, never copied to teams, never editable in team
# settings, looked up by type_name (TicketType.personal_repo_issue).
# ---------------------------------------------------------------------------
TICKET_TYPE_SEED_ROWS = [
  { id: 1, type_name: 'issue',    ident_prefix: 'I', name_i18n_key: 'ticket_type.issue',    color: '#4B9CF5', icon: 'type_issue',    serial: 1, visible: true, ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 2, type_name: 'bug',      ident_prefix: 'B', name_i18n_key: 'ticket_type.bug',      color: '#EC0019', icon: 'type_bug',      serial: 2, visible: true, ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 3, type_name: 'feature',  ident_prefix: 'F', name_i18n_key: 'ticket_type.feature',  color: '#4BAF50', icon: 'type_feature',  serial: 3, visible: true, ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 4, type_name: 'question', ident_prefix: 'Q', name_i18n_key: 'ticket_type.question', color: '#FEBC08', icon: 'type_question', serial: 4, visible: true, ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 5, type_name: 'chore',    ident_prefix: 'C', name_i18n_key: 'ticket_type.chore',    color: '#8C92A4', icon: 'type_chore',    serial: 5, visible: true, ticket_state_set_id: 1, ticket_priority_set_id: 1 },
  { id: 6, type_name: 'repo_issue', ident_prefix: 'R', name_i18n_key: 'ticket_type.repo_issue', color: '#6E56CF', icon: 'type_repo_issue', serial: 6, visible: false, ticket_state_set_id: 4, ticket_priority_set_id: 4 }
].freeze

# ---------------------------------------------------------------------------
# TicketField — system fields, one row per (ticket_field_set_id, field_key)
# ticket_field_set_id: 1=issue, 2=bug, 3=feature, 4=question, 5=chore, 6=repo_issue
# ---------------------------------------------------------------------------
TICKET_FIELD_SEED_ROWS = [
  # title & description are field-backed system fields present on every type
  # (the tickets table no longer carries those columns).
  # Issue (ticket_field_set_id=1): cf_title, cf_description, cf_deadline, cf_started_at, cf_finished_at,
  #   cf_plan_started_at, cf_story_point
  # (cf_branch stays for repo tickets: PR close linkage reads field_value_for('cf_branch'))
  { id: 1, ticket_field_set_id: 1, field_key: 'cf_title',           value_type: 'text',     name_i18n_key: 'fields.title',           sort: 1 },
  { id: 2, ticket_field_set_id: 1, field_key: 'cf_description',     value_type: 'textarea', name_i18n_key: 'fields.description',     sort: 2 },
  { id: 3, ticket_field_set_id: 1, field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort: 3 },
  { id: 4, ticket_field_set_id: 1, field_key: 'cf_started_at',      value_type: 'datetime', name_i18n_key: 'fields.started_at',      sort: 4 },
  { id: 5, ticket_field_set_id: 1, field_key: 'cf_finished_at',     value_type: 'datetime', name_i18n_key: 'fields.finished_at',     sort: 5 },
  { id: 6, ticket_field_set_id: 1, field_key: 'cf_plan_started_at', value_type: 'datetime', name_i18n_key: 'fields.plan_started_at', sort: 6 },
  { id: 7, ticket_field_set_id: 1, field_key: 'cf_story_point',     value_type: 'number',   name_i18n_key: 'fields.story_point',     sort: 7 },
  # Bug (ticket_field_set_id=2): cf_title, cf_description, cf_deadline, cf_started_at, cf_finished_at, cf_branch
  { id: 8,  ticket_field_set_id: 2, field_key: 'cf_title',       value_type: 'text',     name_i18n_key: 'fields.title',       sort: 1 },
  { id: 9,  ticket_field_set_id: 2, field_key: 'cf_description', value_type: 'textarea', name_i18n_key: 'fields.description', sort: 2 },
  { id: 10, ticket_field_set_id: 2, field_key: 'cf_deadline',     value_type: 'datetime', name_i18n_key: 'fields.deadline',    sort: 3 },
  { id: 11, ticket_field_set_id: 2, field_key: 'cf_started_at',   value_type: 'datetime', name_i18n_key: 'fields.started_at',  sort: 4 },
  { id: 12, ticket_field_set_id: 2, field_key: 'cf_finished_at',  value_type: 'datetime', name_i18n_key: 'fields.finished_at', sort: 5 },
  { id: 13, ticket_field_set_id: 2, field_key: 'cf_branch',       value_type: 'text',     name_i18n_key: 'fields.branch',      sort: 6 },
  # Feature (ticket_field_set_id=3): cf_title, cf_description, cf_deadline, cf_started_at, cf_finished_at,
  #   cf_plan_started_at, cf_story_point
  { id: 14, ticket_field_set_id: 3, field_key: 'cf_title',           value_type: 'text',     name_i18n_key: 'fields.title',           sort: 1 },
  { id: 15, ticket_field_set_id: 3, field_key: 'cf_description',     value_type: 'textarea', name_i18n_key: 'fields.description',     sort: 2 },
  { id: 16, ticket_field_set_id: 3, field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort: 3 },
  { id: 17, ticket_field_set_id: 3, field_key: 'cf_started_at',      value_type: 'datetime', name_i18n_key: 'fields.started_at',      sort: 4 },
  { id: 18, ticket_field_set_id: 3, field_key: 'cf_finished_at',     value_type: 'datetime', name_i18n_key: 'fields.finished_at',     sort: 5 },
  { id: 19, ticket_field_set_id: 3, field_key: 'cf_plan_started_at', value_type: 'datetime', name_i18n_key: 'fields.plan_started_at', sort: 6 },
  { id: 20, ticket_field_set_id: 3, field_key: 'cf_story_point',     value_type: 'number',   name_i18n_key: 'fields.story_point',     sort: 7 },
  # Question (ticket_field_set_id=4): cf_title, cf_description, cf_deadline
  { id: 21, ticket_field_set_id: 4, field_key: 'cf_title',       value_type: 'text',     name_i18n_key: 'fields.title',       sort: 1 },
  { id: 22, ticket_field_set_id: 4, field_key: 'cf_description', value_type: 'textarea', name_i18n_key: 'fields.description', sort: 2 },
  { id: 23, ticket_field_set_id: 4, field_key: 'cf_deadline',    value_type: 'datetime', name_i18n_key: 'fields.deadline',    sort: 3 },
  # Chore (ticket_field_set_id=5): cf_title, cf_description, cf_deadline, cf_started_at, cf_finished_at
  { id: 24, ticket_field_set_id: 5, field_key: 'cf_title',       value_type: 'text',     name_i18n_key: 'fields.title',       sort: 1 },
  { id: 25, ticket_field_set_id: 5, field_key: 'cf_description', value_type: 'textarea', name_i18n_key: 'fields.description', sort: 2 },
  { id: 26, ticket_field_set_id: 5, field_key: 'cf_deadline',    value_type: 'datetime', name_i18n_key: 'fields.deadline',    sort: 3 },
  { id: 27, ticket_field_set_id: 5, field_key: 'cf_started_at',  value_type: 'datetime', name_i18n_key: 'fields.started_at',  sort: 4 },
  { id: 28, ticket_field_set_id: 5, field_key: 'cf_finished_at', value_type: 'datetime', name_i18n_key: 'fields.finished_at', sort: 5 },
  # Repo issue (ticket_field_set_id=6): cf_title, cf_description, cf_deadline, cf_branch
  { id: 29, ticket_field_set_id: 6, field_key: 'cf_title',       value_type: 'text',     name_i18n_key: 'fields.title',       sort: 1 },
  { id: 30, ticket_field_set_id: 6, field_key: 'cf_description', value_type: 'textarea', name_i18n_key: 'fields.description', sort: 2 },
  { id: 31, ticket_field_set_id: 6, field_key: 'cf_deadline',    value_type: 'datetime', name_i18n_key: 'fields.deadline',    sort: 3 },
  { id: 32, ticket_field_set_id: 6, field_key: 'cf_branch',      value_type: 'text',     name_i18n_key: 'fields.branch',      sort: 4 }
].freeze

# ---------------------------------------------------------------------------
# Global system rows that exist now but are no longer in SEED_ROWS (stale):
# these, and only these, get deleted below. Rows still in SEED_ROWS are
# upserted in place, so tickets referencing them (e.g. personal-repo issues
# on the global repo_issue type) never block a re-run.
# ---------------------------------------------------------------------------
def stale_ids(scope, seed_rows)
  scope.where.not(id: seed_rows.map { |row| row[:id] }).pluck(:id)
end

stale_priority_set_ids = stale_ids(TicketPrioritySet.where(team_id: nil, is_system: true), PRIORITY_SET_SEED_ROWS)
stale_priority_ids     = stale_ids(TicketPriority.where(
  ticket_priority_set_id: TicketPrioritySet.where(team_id: nil, is_system: true).select(:id), is_system: true
), PRIORITY_SEED_ROWS)
stale_state_set_ids    = stale_ids(TicketStateSet.where(team_id: nil, is_system: true), STATE_SET_SEED_ROWS)
stale_state_ids        = stale_ids(TicketState.where(
  ticket_state_set_id: TicketStateSet.where(team_id: nil, is_system: true).select(:id), is_system: true
), STATE_SEED_ROWS)
stale_type_ids         = stale_ids(TicketType.where(team_id: nil, is_system: true), TICKET_TYPE_SEED_ROWS)
stale_field_ids        = stale_ids(TicketField.where(
  ticket_field_set_id: TicketType.where(team_id: nil, is_system: true).select(:id), is_system: true
), TICKET_FIELD_SEED_ROWS)

# ---------------------------------------------------------------------------
# Abort instead of corrupting data if a stale row is still referenced by
# live rows. tickets.field_set_id, teams.ticket_*_set_id are also protected
# by a real DB foreign key; tickets.priority_id (a TicketPriority#level
# within the type's priority set), tickets.state_id and
# ticket_field_values.field_id are NOT, so these checks are the only thing
# standing between this script and orphaned data.
# ---------------------------------------------------------------------------
assert_no_live_references!(TicketPrioritySet, stale_priority_set_ids, 'teams rows (ticket_priority_set_id)',
                            'SELECT COUNT(*) FROM teams WHERE ticket_priority_set_id IN (?)')
assert_no_live_references!(TicketPriority, stale_priority_ids, 'tickets rows (priority_id level)', <<~SQL)
  SELECT COUNT(*) FROM tickets t
  JOIN ticket_types tt ON tt.id = t.field_set_id
  JOIN ticket_priorities p ON p.ticket_priority_set_id = tt.ticket_priority_set_id AND p.level = t.priority_id
  WHERE p.id IN (?)
SQL
assert_no_live_references!(TicketStateSet, stale_state_set_ids, 'teams rows (ticket_state_set_id)',
                            'SELECT COUNT(*) FROM teams WHERE ticket_state_set_id IN (?)')
assert_no_live_references!(TicketState, stale_state_ids, 'tickets rows (state_id)',
                            'SELECT COUNT(*) FROM tickets WHERE state_id IN (?)')
assert_no_live_references!(TicketType, stale_type_ids, 'tickets rows (field_set_id)',
                            'SELECT COUNT(*) FROM tickets WHERE field_set_id IN (?)')
assert_no_live_references!(TicketField, stale_field_ids, 'ticket_field_values rows (field_id)',
                            'SELECT COUNT(*) FROM ticket_field_values WHERE field_id IN (?)')

ActiveRecord::Base.transaction do
  # Delete stale children before parents so foreign keys never point at a
  # row that no longer exists mid-run.
  delete_global_system_rows!(TicketField, stale_field_ids)
  delete_global_system_rows!(TicketType, stale_type_ids)
  delete_global_system_rows!(TicketPriority, stale_priority_ids)
  delete_global_system_rows!(TicketPrioritySet, stale_priority_set_ids)
  delete_global_system_rows!(TicketState, stale_state_ids)
  delete_global_system_rows!(TicketStateSet, stale_state_set_ids)

  # Upsert parents before children, in the current SEED_ROWS shape.
  seed_global_system_rows!(TicketPrioritySet, PRIORITY_SET_SEED_ROWS)
  seed_global_system_rows!(TicketPriority, PRIORITY_SEED_ROWS, extra_attrs: { is_system: true })
  seed_global_system_rows!(TicketStateSet, STATE_SET_SEED_ROWS)
  seed_global_system_rows!(TicketState, STATE_SEED_ROWS, extra_attrs: { is_system: true, title: nil })
  seed_global_system_rows!(TicketType, TICKET_TYPE_SEED_ROWS, extra_attrs: { is_system: true, team_id: nil, name: nil })
  seed_global_system_rows!(TicketField, TICKET_FIELD_SEED_ROWS, extra_attrs: {
    is_system:     true,
    is_hidden:     false,
    is_required:   false,
    display_width: 120
  })
end
