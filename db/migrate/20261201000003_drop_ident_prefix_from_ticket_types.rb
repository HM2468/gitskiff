# frozen_string_literal: true

# ident_prefix was the single letter of the old random ticket idents
# (#I7H0M3). Ticket idents are "<ident_key>-<ident_iid>" (ISSUE-123) since
# 20261201000001 and nothing reads the prefix any more. Dropping the column
# takes its two partial unique indexes (idx_ticket_types_*_ident_prefix)
# along; the ident_key indexes stay the DB-level guard.
class DropIdentPrefixFromTicketTypes < ActiveRecord::Migration[8.1]
  def up
    remove_column :ticket_types, :ident_prefix
  end

  def down
    add_column :ticket_types, :ident_prefix, :string, limit: 1

    # The old prefixes cannot be reconstructed; every row gets a letter by
    # its position within its scope (team, or the global templates)
    execute <<~SQL
      UPDATE ticket_types t
      SET ident_prefix = chr(65 + ranked.rn - 1)
      FROM (
        SELECT id, row_number() OVER (PARTITION BY team_id ORDER BY id) AS rn
        FROM ticket_types
      ) ranked
      WHERE ranked.id = t.id
    SQL

    add_index :ticket_types, :ident_prefix, name: :idx_ticket_types_system_ident_prefix, unique: true,
              where: 'team_id IS NULL AND ident_prefix IS NOT NULL'
    add_index :ticket_types, [ :team_id, :ident_prefix ], name: :idx_ticket_types_team_ident_prefix, unique: true,
              where: 'team_id IS NOT NULL AND ident_prefix IS NOT NULL'
  end
end
