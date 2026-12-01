# frozen_string_literal: true

# The Jira-style ticket key: tickets are numbered per ticket type and shown
# as "<ident_key>-<iid>" (ISSUE-123). The key lives on the type, never on the
# tickets, so changing a type's key relabels its existing tickets at once.
# Uppercase letters / digits, a letter first, at most five characters.
#
# Existing rows get a key derived from their name so no type is left without
# one; the seeded system types get hand-picked keys. Keys are unique per team
# and among the global system templates, like ident_prefix.
class AddIdentKeyToTicketTypes < ActiveRecord::Migration[8.1]
  MAX_LENGTH = 5
  SYSTEM_TYPE_KEYS = {
    'issue'      => 'ISSUE',
    'bug'        => 'BUG',
    'feature'    => 'FEAT',
    'question'   => 'QUEST',
    'chore'      => 'CHORE',
    'repo_issue' => 'REPO'
  }.freeze

  def up
    add_column :ticket_types, :ident_key, :string, limit: MAX_LENGTH

    backfill_ident_keys

    add_index :ticket_types, :ident_key,
              name: 'idx_ticket_types_system_ident_key', unique: true,
              where: 'team_id IS NULL AND ident_key IS NOT NULL'
    add_index :ticket_types, [ :team_id, :ident_key ],
              name: 'idx_ticket_types_team_ident_key', unique: true,
              where: 'team_id IS NOT NULL AND ident_key IS NOT NULL'
  end

  def down
    remove_index :ticket_types, name: 'idx_ticket_types_team_ident_key'
    remove_index :ticket_types, name: 'idx_ticket_types_system_ident_key'
    remove_column :ticket_types, :ident_key
  end

  private

  # A team's copies of the system templates take the templates' keys: the
  # global template drops out of a team's scope (TicketType.for_team) once
  # the team owns a copy of that type. Every other row avoids the keys
  # already taken in its scope — the other global rows for a global row; a
  # team's rows plus the visible global templates it did not copy for a team
  # row. A derived key that collides gets a numeric tail (FEAT2, FEAT3).
  def backfill_ident_keys
    rows = select_rows('SELECT id, team_id, type_name, is_system, visible, name FROM ticket_types ORDER BY team_id NULLS FIRST, id')
    globals, team_rows = rows.partition { |_, team_id, *, _| team_id.nil? }

    global_keys = assign_keys(globals, Set.new)
    template_keys = globals.to_h do |id, _, type_name, is_system, visible, _|
      [ type_name, (global_keys[id] if is_system && visible) ]
    end.compact
    copied = Hash.new { |h, k| h[k] = Set.new }
    team_rows.each { |_, team_id, type_name, is_system, *, _| copied[team_id] << type_name if is_system }

    team_rows.group_by { |_, team_id, *, _| team_id }.each do |team_id, team_types|
      # The templates the team did not copy stay usable by it (TicketType.for_team)
      taken = template_keys.reject { |type_name, _| copied[team_id].include?(type_name) }.values.to_set
      assign_keys(team_types, taken)
    end
  end

  # Writes a key for every row, avoiding +taken+; returns { id => key }
  def assign_keys(rows, taken)
    keys = {}
    rows.each do |id, _, type_name, is_system, _, name|
      base = is_system ? SYSTEM_TYPE_KEYS[type_name] : nil
      base ||= derive_key(name)
      next if base.blank?

      keys[id] = free_key(base, taken | keys.values)
      execute("UPDATE ticket_types SET ident_key = '#{keys[id]}' WHERE id = #{id}")
    end
    keys
  end

  # First letters / digits of the name with a leading digit dropped:
  # "Bug" => BUG, "Design review" => DESIG, "2024 roadmap" => ROADM.
  def derive_key(name)
    cleaned = name.to_s.upcase.gsub(/[^A-Z0-9]/, '').sub(/\A\d+/, '')
    cleaned[0, MAX_LENGTH]
  end

  # Appends the counter, trimming the tail only when the result would
  # exceed MAX_LENGTH: FEAT => FEAT2, ISSUE => ISSU2.
  def free_key(base, taken)
    return base unless taken.include?(base)

    (2..99).each do |n|
      candidate = "#{base[0, [MAX_LENGTH - n.to_s.length, 1].max]}#{n}"
      return candidate unless taken.include?(candidate)
    end
    raise "no free ident key for #{base}"
  end
end
