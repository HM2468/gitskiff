# frozen_string_literal: true

# The Jira-style ticket key: tickets are numbered per ticket type and shown
# as "<ident_key>-<iid>" (ISSUE-123). The key lives on the type, never on the
# tickets, so changing a type's key relabels its existing tickets at once.
# Uppercase letters / digits, a letter first, at most five characters.
#
# Existing rows get a key derived from the letters of their name so no type
# is left without one; the seeded system types get hand-picked keys (and a
# team's copy of a template takes the template's key). Keys are unique per
# team and among the global system templates, like ident_prefix.
class AddIdentKeyToTicketTypes < ActiveRecord::Migration[8.1]
  MAX_LENGTH = 5
  MIN_LENGTH = 2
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
  # row. A derived key that is taken falls back to the type_name's letters,
  # and only when those are taken too to a numeric tail (FEAT2).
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

  # Writes a key for every row, avoiding +taken+; returns { id => key }.
  # System rows go first so a copy keeps its template's key over a custom
  # type whose name would derive the same one.
  def assign_keys(rows, taken)
    keys = {}
    rows.sort_by { |row| row[3] ? 0 : 1 }.each do |id, _, type_name, is_system, _, name|
      key = free_key(is_system ? SYSTEM_TYPE_KEYS[type_name] : nil, name, type_name, taken | keys.values)
      next if key.blank?

      keys[id] = key
      execute("UPDATE ticket_types SET ident_key = '#{key}' WHERE id = #{id}")
    end
    keys
  end

  # Letters of the name only — a number in the name ("Epic 2", "2024
  # roadmap") never lands in the key — cut to the key length:
  # "Bug" => BUG, "Design review" => DESIG, "2024 roadmap" => ROADM.
  def derive_key(name)
    name.to_s.upcase.gsub(/[^A-Z]/, '')[0, MAX_LENGTH]
  end

  # The hand-picked key when free, else the first free key of at least
  # MIN_LENGTH letters derived from the name, then from the type_name; only
  # when all of them are taken does the first candidate get a counter,
  # trimming its tail when the result would exceed MAX_LENGTH:
  # FEAT => FEAT2, ISSUE => ISSU2.
  def free_key(base, name, type_name, taken)
    candidates = [ base, derive_key(name), derive_key(type_name) ].compact_blank
    candidates.each do |candidate|
      return candidate if candidate.length >= MIN_LENGTH && !taken.include?(candidate)
    end

    suffix_key(candidates.first, taken)
  end

  def suffix_key(base, taken)
    return if base.blank?

    (2..99).each do |n|
      candidate = "#{base[0, [ MAX_LENGTH - n.to_s.length, 1 ].max]}#{n}"
      return candidate unless taken.include?(candidate)
    end
    raise "no free ident key for #{base}"
  end
end
