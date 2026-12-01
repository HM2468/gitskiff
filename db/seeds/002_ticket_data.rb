# Idempotent seed for all ticket system data.
#
# Every run makes the *global* system rows (team_id: nil, is_system: true)
# for each table match this file's SEED_ROWS: seed rows carry no id (the
# database generates it) and are matched to existing rows by a natural key
# (see SEED_KEYS); matched rows are updated in place, missing ones inserted,
# and global rows no longer listed here are deleted. Child rows reference
# their parent by its natural key (priority_set / state_set / ticket_type),
# resolved to the parent's database id at seed time.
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

# { natural key values => id } of the rows in `scope`
def ids_by_key(scope, key)
  scope.pluck(*key, :id).to_h { |row| [ row[0...-1], row.last ] }
end

# Replaces each row's parent reference (`ref`, the parent's natural key) with
# the parent's id (`foreign_key`); nil when the parent does not exist yet.
def resolve_parent(seed_rows, ref, foreign_key, parent_ids)
  seed_rows.map { |row| row.except(ref).merge(foreign_key => parent_ids[[ row[ref] ]]) }
end

# Rows matched by natural key keep their id and are updated in place
# (created_at kept, updated_at refreshed); the rest are inserted and get a
# database id. Returns the fresh { natural key => id } map for child rows.
def seed_global_system_rows!(model, scope, key, seed_rows, extra_attrs: {})
  ids = ids_by_key(scope, key)
  rows = seed_rows.map { |row| row.merge(extra_attrs) }
  present, missing = rows.partition { |row| ids.key?(row.values_at(*key)) }
  model.upsert_all(present.map { |row| row.merge(id: ids[row.values_at(*key)]) }, unique_by: :id) if present.any?
  model.insert_all(missing) if missing.any?
  puts "==> #{model.name}: upserted #{rows.size} system rows"
  ids_by_key(scope, key)
end

# ---------------------------------------------------------------------------
# TicketPrioritySet — 4 system sets
# Severity, P-Level, Urgency (team presets),
# repo_issue (hidden: only the global repo_issue type uses it)
# ---------------------------------------------------------------------------
PRIORITY_SET_SEED_ROWS = [
  { name: nil, name_i18n_key: 'ticket_priority_presets.severity', is_system: true, team_id: nil },
  { name: nil, name_i18n_key: 'ticket_priority_presets.p_level',  is_system: true, team_id: nil },
  { name: nil, name_i18n_key: 'ticket_priority_presets.urgency',  is_system: true, team_id: nil },
  { name: nil, name_i18n_key: 'ticket_priority_presets.repo_issue', is_system: true, team_id: nil }
].freeze

# ---------------------------------------------------------------------------
# TicketPriority — 4 sets × 5 levels = 20 rows
# priority_set: the set's name_i18n_key
# ---------------------------------------------------------------------------
PRIORITY_SEED_ROWS = [
  # Severity
  { priority_set: 'ticket_priority_presets.severity', level: 0, name_i18n_key: 'ticket_priorities.none',     color: '#8C92A4', serial: 0 },
  { priority_set: 'ticket_priority_presets.severity', level: 1, name_i18n_key: 'ticket_priorities.trivial',  color: '#4BAF50', serial: 1 },
  { priority_set: 'ticket_priority_presets.severity', level: 2, name_i18n_key: 'ticket_priorities.minor',    color: '#FEBC08', serial: 2 },
  { priority_set: 'ticket_priority_presets.severity', level: 3, name_i18n_key: 'ticket_priorities.major',    color: '#FE7300', serial: 3 },
  { priority_set: 'ticket_priority_presets.severity', level: 4, name_i18n_key: 'ticket_priorities.critical', color: '#EC0019', serial: 4 },
  # P-Level
  { priority_set: 'ticket_priority_presets.p_level', level: 0, name_i18n_key: 'ticket_priorities.none', color: '#8C92A4', serial: 0 },
  { priority_set: 'ticket_priority_presets.p_level', level: 1, name_i18n_key: 'ticket_priorities.p3',   color: '#4BAF50', serial: 1 },
  { priority_set: 'ticket_priority_presets.p_level', level: 2, name_i18n_key: 'ticket_priorities.p2',   color: '#FEBC08', serial: 2 },
  { priority_set: 'ticket_priority_presets.p_level', level: 3, name_i18n_key: 'ticket_priorities.p1',   color: '#FE7300', serial: 3 },
  { priority_set: 'ticket_priority_presets.p_level', level: 4, name_i18n_key: 'ticket_priorities.p0',   color: '#EC0019', serial: 4 },
  # Urgency
  { priority_set: 'ticket_priority_presets.urgency', level: 0, name_i18n_key: 'ticket_priorities.none',   color: '#8C92A4', serial: 0 },
  { priority_set: 'ticket_priority_presets.urgency', level: 1, name_i18n_key: 'ticket_priorities.low',    color: '#4BAF50', serial: 1 },
  { priority_set: 'ticket_priority_presets.urgency', level: 2, name_i18n_key: 'ticket_priorities.medium', color: '#FEBC08', serial: 2 },
  { priority_set: 'ticket_priority_presets.urgency', level: 3, name_i18n_key: 'ticket_priorities.high',   color: '#FE7300', serial: 3 },
  { priority_set: 'ticket_priority_presets.urgency', level: 4, name_i18n_key: 'ticket_priorities.urgent', color: '#EC0019', serial: 4 },
  # repo_issue
  { priority_set: 'ticket_priority_presets.repo_issue', level: 0, name_i18n_key: 'ticket_priorities.none',   color: '#8C92A4', serial: 0 },
  { priority_set: 'ticket_priority_presets.repo_issue', level: 1, name_i18n_key: 'ticket_priorities.low',    color: '#4BAF50', serial: 1 },
  { priority_set: 'ticket_priority_presets.repo_issue', level: 2, name_i18n_key: 'ticket_priorities.medium', color: '#FEBC08', serial: 2 },
  { priority_set: 'ticket_priority_presets.repo_issue', level: 3, name_i18n_key: 'ticket_priorities.high',   color: '#FE7300', serial: 3 },
  { priority_set: 'ticket_priority_presets.repo_issue', level: 4, name_i18n_key: 'ticket_priorities.urgent', color: '#EC0019', serial: 4 }
].freeze

# ---------------------------------------------------------------------------
# TicketStateSet — 3 system presets + 1 hidden set
# Kanban, Scrum, Linear (team presets),
# repo_issue (hidden: only the global repo_issue type uses it)
# ---------------------------------------------------------------------------
STATE_SET_SEED_ROWS = [
  { name_i18n_key: 'ticket_state_presets.kanban', is_system: true, team_id: nil },
  { name_i18n_key: 'ticket_state_presets.scrum',  is_system: true, team_id: nil },
  { name_i18n_key: 'ticket_state_presets.linear', is_system: true, team_id: nil },
  { name_i18n_key: 'ticket_state_presets.repo_issue', is_system: true, team_id: nil }
].freeze

# ---------------------------------------------------------------------------
# TicketState — 4 sets × varying states = 18 rows
# state_set: the set's name_i18n_key
# ---------------------------------------------------------------------------
STATE_SEED_ROWS = [
  # Kanban
  { state_set: 'ticket_state_presets.kanban', title_i18n_key: 'ticket_states.todo',        phase: 'not_started',        color: '#8C92A4', icon: 'state-todo',     serial: 1, state_to_any: true  },
  { state_set: 'ticket_state_presets.kanban', title_i18n_key: 'ticket_states.in_progress', phase: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2, state_to_any: true  },
  { state_set: 'ticket_state_presets.kanban', title_i18n_key: 'ticket_states.done',        phase: 'resolved',      color: '#4BAF50', icon: 'state-done',     serial: 3, state_to_any: false },
  { state_set: 'ticket_state_presets.kanban', title_i18n_key: 'ticket_states.canceled',    phase: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 4, state_to_any: false },
  # Scrum
  { state_set: 'ticket_state_presets.scrum', title_i18n_key: 'ticket_states.backlog',     phase: 'not_started',        color: '#8C92A4', icon: 'state-backlog',  serial: 1, state_to_any: true  },
  { state_set: 'ticket_state_presets.scrum', title_i18n_key: 'ticket_states.in_sprint',   phase: 'progressing', color: '#4B9CF5', icon: 'state-sprint',   serial: 2, state_to_any: true  },
  { state_set: 'ticket_state_presets.scrum', title_i18n_key: 'ticket_states.in_review',   phase: 'progressing', color: '#FEBC08', icon: 'state-review',   serial: 3, state_to_any: true  },
  { state_set: 'ticket_state_presets.scrum', title_i18n_key: 'ticket_states.done',        phase: 'resolved',      color: '#4BAF50', icon: 'state-done',     serial: 4, state_to_any: false },
  { state_set: 'ticket_state_presets.scrum', title_i18n_key: 'ticket_states.canceled',    phase: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 5, state_to_any: false },
  # Linear
  { state_set: 'ticket_state_presets.linear', title_i18n_key: 'ticket_states.backlog',     phase: 'not_started',        color: '#8C92A4', icon: 'state-backlog',  serial: 1, state_to_any: true  },
  { state_set: 'ticket_state_presets.linear', title_i18n_key: 'ticket_states.in_progress', phase: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2, state_to_any: true  },
  { state_set: 'ticket_state_presets.linear', title_i18n_key: 'ticket_states.in_review',   phase: 'progressing', color: '#FEBC08', icon: 'state-review',   serial: 3, state_to_any: true  },
  { state_set: 'ticket_state_presets.linear', title_i18n_key: 'ticket_states.done',        phase: 'resolved',      color: '#4BAF50', icon: 'state-done',     serial: 4, state_to_any: false },
  { state_set: 'ticket_state_presets.linear', title_i18n_key: 'ticket_states.canceled',    phase: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 5, state_to_any: false },
  # repo_issue
  { state_set: 'ticket_state_presets.repo_issue', title_i18n_key: 'ticket_states.open',        phase: 'not_started',        color: '#8C92A4', icon: 'state-todo',     serial: 1, state_to_any: true  },
  { state_set: 'ticket_state_presets.repo_issue', title_i18n_key: 'ticket_states.in_progress', phase: 'progressing', color: '#4B9CF5', icon: 'state-progress', serial: 2, state_to_any: true  },
  { state_set: 'ticket_state_presets.repo_issue', title_i18n_key: 'ticket_states.closed',      phase: 'resolved',      color: '#4BAF50', icon: 'state-done',     serial: 3, state_to_any: false },
  { state_set: 'ticket_state_presets.repo_issue', title_i18n_key: 'ticket_states.not_planned', phase: 'rejected',    color: '#EC0019', icon: 'state-canceled', serial: 4, state_to_any: false }
].freeze

# ---------------------------------------------------------------------------
# TicketType — 6 system rows
# Team types default to the Kanban state set and the Severity priority set.
# repo_issue is pinned to the hidden repo_issue sets and backs personal-repo issues only (team repos use the team's
# `issue` type): invisible, never copied to teams, never editable in team
# settings, looked up by type_name (TicketType.personal_repo_issue).
# ---------------------------------------------------------------------------
TICKET_TYPE_SEED_ROWS = [
  { type_name: 'issue',    ident_prefix: 'I', ident_key: 'ISSUE', name_i18n_key: 'ticket_type.issue',    color: '#4B9CF5', icon: 'type_issue',    serial: 1, visible: true, state_set: 'ticket_state_presets.kanban', priority_set: 'ticket_priority_presets.severity' },
  { type_name: 'bug',      ident_prefix: 'B', ident_key: 'BUG', name_i18n_key: 'ticket_type.bug',      color: '#FEBC08', icon: 'type_bug',      serial: 2, visible: true, state_set: 'ticket_state_presets.kanban', priority_set: 'ticket_priority_presets.severity' },
  { type_name: 'feature',  ident_prefix: 'F', ident_key: 'FEAT', name_i18n_key: 'ticket_type.feature',  color: '#4BAF50', icon: 'type_feature',  serial: 3, visible: true, state_set: 'ticket_state_presets.kanban', priority_set: 'ticket_priority_presets.severity' },
  { type_name: 'vulnerability', ident_prefix: 'V', ident_key: 'VULN', name_i18n_key: 'ticket_type.vulnerability', color: '#EC0019', icon: 'type_vulnerability', serial: 4, visible: true, state_set: 'ticket_state_presets.kanban', priority_set: 'ticket_priority_presets.severity' },
  { type_name: 'chore',    ident_prefix: 'C', ident_key: 'CHORE', name_i18n_key: 'ticket_type.chore',    color: '#8C92A4', icon: 'type_chore',    serial: 5, visible: true, state_set: 'ticket_state_presets.kanban', priority_set: 'ticket_priority_presets.severity' },
  { type_name: 'repo_issue', ident_prefix: 'R', ident_key: 'REPO', name_i18n_key: 'ticket_type.repo_issue', color: '#6E56CF', icon: 'type_repo_issue', serial: 6, visible: false, state_set: 'ticket_state_presets.repo_issue', priority_set: 'ticket_priority_presets.repo_issue' }
].freeze

# ---------------------------------------------------------------------------
# TicketField — system fields, one row per (ticket type, field_key)
# ticket_type: the type's type_name
# ---------------------------------------------------------------------------
TICKET_FIELD_SEED_ROWS = [
  # title & description are field-backed system fields present on every type
  # (the tickets table no longer carries those columns).
  # Issue: cf_title, cf_description, cf_deadline, cf_started_at, cf_finished_at,
  #   cf_plan_started_at, cf_story_point
  # (cf_branch stays for repo tickets: PR close linkage reads field_value_for('cf_branch'))
  { ticket_type: 'issue', field_key: 'cf_title',           value_type: 'text',     name_i18n_key: 'fields.title',           sort: 1 },
  { ticket_type: 'issue', field_key: 'cf_description',     value_type: 'textarea', name_i18n_key: 'fields.description',     sort: 2 },
  { ticket_type: 'issue', field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort: 3 },
  { ticket_type: 'issue', field_key: 'cf_started_at',      value_type: 'datetime', name_i18n_key: 'fields.started_at',      sort: 4 },
  { ticket_type: 'issue', field_key: 'cf_finished_at',     value_type: 'datetime', name_i18n_key: 'fields.finished_at',     sort: 5 },
  { ticket_type: 'issue', field_key: 'cf_plan_started_at', value_type: 'datetime', name_i18n_key: 'fields.plan_started_at', sort: 6 },
  { ticket_type: 'issue', field_key: 'cf_story_point',     value_type: 'number',   name_i18n_key: 'fields.story_point',     sort: 7 },
  # Bug: cf_title, cf_description, cf_deadline, cf_started_at, cf_finished_at, cf_branch
  { ticket_type: 'bug', field_key: 'cf_title',       value_type: 'text',     name_i18n_key: 'fields.title',       sort: 1 },
  { ticket_type: 'bug', field_key: 'cf_description', value_type: 'textarea', name_i18n_key: 'fields.description', sort: 2 },
  { ticket_type: 'bug', field_key: 'cf_deadline',     value_type: 'datetime', name_i18n_key: 'fields.deadline',    sort: 3 },
  { ticket_type: 'bug', field_key: 'cf_started_at',   value_type: 'datetime', name_i18n_key: 'fields.started_at',  sort: 4 },
  { ticket_type: 'bug', field_key: 'cf_finished_at',  value_type: 'datetime', name_i18n_key: 'fields.finished_at', sort: 5 },
  { ticket_type: 'bug', field_key: 'cf_branch',       value_type: 'text',     name_i18n_key: 'fields.branch',      sort: 6 },
  # Feature: cf_title, cf_description, cf_deadline, cf_started_at, cf_finished_at,
  #   cf_plan_started_at, cf_story_point
  { ticket_type: 'feature', field_key: 'cf_title',           value_type: 'text',     name_i18n_key: 'fields.title',           sort: 1 },
  { ticket_type: 'feature', field_key: 'cf_description',     value_type: 'textarea', name_i18n_key: 'fields.description',     sort: 2 },
  { ticket_type: 'feature', field_key: 'cf_deadline',        value_type: 'datetime', name_i18n_key: 'fields.deadline',        sort: 3 },
  { ticket_type: 'feature', field_key: 'cf_started_at',      value_type: 'datetime', name_i18n_key: 'fields.started_at',      sort: 4 },
  { ticket_type: 'feature', field_key: 'cf_finished_at',     value_type: 'datetime', name_i18n_key: 'fields.finished_at',     sort: 5 },
  { ticket_type: 'feature', field_key: 'cf_plan_started_at', value_type: 'datetime', name_i18n_key: 'fields.plan_started_at', sort: 6 },
  { ticket_type: 'feature', field_key: 'cf_story_point',     value_type: 'number',   name_i18n_key: 'fields.story_point',     sort: 7 },
  # Vulnerability: cf_title, cf_description, cf_deadline
  { ticket_type: 'vulnerability', field_key: 'cf_title',       value_type: 'text',     name_i18n_key: 'fields.title',       sort: 1 },
  { ticket_type: 'vulnerability', field_key: 'cf_description', value_type: 'textarea', name_i18n_key: 'fields.description', sort: 2 },
  { ticket_type: 'vulnerability', field_key: 'cf_deadline',    value_type: 'datetime', name_i18n_key: 'fields.deadline',    sort: 3 },
  # Chore: cf_title, cf_description, cf_deadline, cf_started_at, cf_finished_at
  { ticket_type: 'chore', field_key: 'cf_title',       value_type: 'text',     name_i18n_key: 'fields.title',       sort: 1 },
  { ticket_type: 'chore', field_key: 'cf_description', value_type: 'textarea', name_i18n_key: 'fields.description', sort: 2 },
  { ticket_type: 'chore', field_key: 'cf_deadline',    value_type: 'datetime', name_i18n_key: 'fields.deadline',    sort: 3 },
  { ticket_type: 'chore', field_key: 'cf_started_at',  value_type: 'datetime', name_i18n_key: 'fields.started_at',  sort: 4 },
  { ticket_type: 'chore', field_key: 'cf_finished_at', value_type: 'datetime', name_i18n_key: 'fields.finished_at', sort: 5 },
  # Repo issue: cf_title, cf_description, cf_deadline, cf_branch
  { ticket_type: 'repo_issue', field_key: 'cf_title',       value_type: 'text',     name_i18n_key: 'fields.title',       sort: 1 },
  { ticket_type: 'repo_issue', field_key: 'cf_description', value_type: 'textarea', name_i18n_key: 'fields.description', sort: 2 },
  { ticket_type: 'repo_issue', field_key: 'cf_deadline',    value_type: 'datetime', name_i18n_key: 'fields.deadline',    sort: 3 },
  { ticket_type: 'repo_issue', field_key: 'cf_branch',      value_type: 'text',     name_i18n_key: 'fields.branch',      sort: 4 }
].freeze

# ---------------------------------------------------------------------------
# Global system rows that exist now but are no longer in SEED_ROWS (stale):
# these, and only these, get deleted below. Rows still in SEED_ROWS are
# upserted in place, so tickets referencing them (e.g. personal-repo issues
# on the global repo_issue type) never block a re-run.
# ---------------------------------------------------------------------------
# Natural keys: the seed rows' identity, used instead of fixed ids
SEED_KEYS = {
  priority_set: [ :name_i18n_key ],
  priority:     [ :ticket_priority_set_id, :level ],
  state_set:    [ :name_i18n_key ],
  state:        [ :ticket_state_set_id, :title_i18n_key ],
  ticket_type:  [ :type_name ],
  field:        [ :ticket_field_set_id, :field_key ]
}.freeze

priority_set_scope = TicketPrioritySet.where(team_id: nil, is_system: true)
priority_scope     = TicketPriority.where(ticket_priority_set_id: priority_set_scope.select(:id), is_system: true)
state_set_scope    = TicketStateSet.where(team_id: nil, is_system: true)
state_scope        = TicketState.where(ticket_state_set_id: state_set_scope.select(:id), is_system: true)
type_scope         = TicketType.where(team_id: nil, is_system: true)
field_scope        = TicketField.where(ticket_field_set_id: type_scope.select(:id), is_system: true)

def stale_ids(scope, key, seed_rows)
  ids_by_key(scope, key).except(*seed_rows.map { |row| row.values_at(*key) }).values
end

# Child seed rows resolved against the parents already in the database (a
# parent that does not exist yet has no children to keep)
priority_set_ids = ids_by_key(priority_set_scope, SEED_KEYS[:priority_set])
state_set_ids    = ids_by_key(state_set_scope, SEED_KEYS[:state_set])
type_ids         = ids_by_key(type_scope, SEED_KEYS[:ticket_type])

stale_priority_set_ids = stale_ids(priority_set_scope, SEED_KEYS[:priority_set], PRIORITY_SET_SEED_ROWS)
stale_priority_ids     = stale_ids(priority_scope, SEED_KEYS[:priority],
                                   resolve_parent(PRIORITY_SEED_ROWS, :priority_set, :ticket_priority_set_id, priority_set_ids))
stale_state_set_ids    = stale_ids(state_set_scope, SEED_KEYS[:state_set], STATE_SET_SEED_ROWS)
stale_state_ids        = stale_ids(state_scope, SEED_KEYS[:state],
                                   resolve_parent(STATE_SEED_ROWS, :state_set, :ticket_state_set_id, state_set_ids))
stale_type_ids         = stale_ids(type_scope, SEED_KEYS[:ticket_type], TICKET_TYPE_SEED_ROWS)
stale_field_ids        = stale_ids(field_scope, SEED_KEYS[:field],
                                   resolve_parent(TICKET_FIELD_SEED_ROWS, :ticket_type, :ticket_field_set_id, type_ids))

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

  # Upsert parents before children; each parent map resolves its children.
  priority_set_ids = seed_global_system_rows!(TicketPrioritySet, priority_set_scope, SEED_KEYS[:priority_set], PRIORITY_SET_SEED_ROWS)
  seed_global_system_rows!(TicketPriority, priority_scope, SEED_KEYS[:priority],
                           resolve_parent(PRIORITY_SEED_ROWS, :priority_set, :ticket_priority_set_id, priority_set_ids),
                           extra_attrs: { is_system: true })
  state_set_ids = seed_global_system_rows!(TicketStateSet, state_set_scope, SEED_KEYS[:state_set], STATE_SET_SEED_ROWS)
  seed_global_system_rows!(TicketState, state_scope, SEED_KEYS[:state],
                           resolve_parent(STATE_SEED_ROWS, :state_set, :ticket_state_set_id, state_set_ids),
                           extra_attrs: { is_system: true, title: nil })
  type_rows = resolve_parent(TICKET_TYPE_SEED_ROWS, :state_set, :ticket_state_set_id, state_set_ids)
  type_rows = resolve_parent(type_rows, :priority_set, :ticket_priority_set_id, priority_set_ids)
  type_ids  = seed_global_system_rows!(TicketType, type_scope, SEED_KEYS[:ticket_type], type_rows,
                                       extra_attrs: { is_system: true, team_id: nil, name: nil })
  seed_global_system_rows!(TicketField, field_scope, SEED_KEYS[:field],
                           resolve_parent(TICKET_FIELD_SEED_ROWS, :ticket_type, :ticket_field_set_id, type_ids),
                           extra_attrs: {
                             is_system:     true,
                             is_hidden:     false,
                             is_required:   false,
                             display_width: 120
                           })
end
