# frozen_string_literal: true

# A ticket ident ("ISSUE-12") must be unique within its team, but the issues
# of a team repository (repo_id > 0) were numbered per repository, so a team
# list could show two VULN-1. Team tickets are now counted per team and type
# whether bound to a repository or not; only personal-repository issues
# (team_id 0) keep the per-repository count.
#
# Colliding team tickets are renumbered first: in each (team, type) the
# oldest ticket keeps the number, the others take the next numbers after the
# current maximum. Then the two unique indexes switch to the new scopes.
class ScopeTicketIdentsToTeams < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      WITH numbered AS (
        SELECT id, team_id, field_set_id,
               row_number() OVER (PARTITION BY team_id, field_set_id, ident_iid ORDER BY id) AS copy
        FROM tickets
        WHERE team_id > 0 AND ident_iid IS NOT NULL
      ),
      maxima AS (
        SELECT team_id, field_set_id, max(ident_iid) AS max_iid
        FROM tickets
        WHERE team_id > 0
        GROUP BY team_id, field_set_id
      ),
      renumbered AS (
        SELECT n.id,
               m.max_iid + row_number() OVER (PARTITION BY n.team_id, n.field_set_id ORDER BY n.id) AS ident_iid
        FROM numbered n
        JOIN maxima m ON m.team_id = n.team_id AND m.field_set_id = n.field_set_id
        WHERE n.copy > 1
      )
      UPDATE tickets t SET ident_iid = r.ident_iid FROM renumbered r WHERE t.id = r.id
    SQL

    remove_index :tickets, name: :idx_tickets_team_type_ident_iid
    remove_index :tickets, name: :idx_tickets_repo_type_ident_iid
    add_index :tickets, [ :team_id, :field_set_id, :ident_iid ], unique: true,
              where: 'team_id > 0 AND ident_iid IS NOT NULL',
              name: :idx_tickets_team_type_ident_iid
    add_index :tickets, [ :repo_id, :field_set_id, :ident_iid ], unique: true,
              where: 'COALESCE(team_id, 0) = 0 AND ident_iid IS NOT NULL',
              name: :idx_tickets_repo_type_ident_iid
  end

  # The renumbered tickets keep their new numbers; a number unique within a
  # team is also unique within each of its repositories, so the old indexes
  # hold again.
  def down
    remove_index :tickets, name: :idx_tickets_team_type_ident_iid
    remove_index :tickets, name: :idx_tickets_repo_type_ident_iid
    add_index :tickets, [ :team_id, :field_set_id, :ident_iid ], unique: true,
              where: 'COALESCE(repo_id, 0) = 0 AND ident_iid IS NOT NULL',
              name: :idx_tickets_team_type_ident_iid
    add_index :tickets, [ :repo_id, :field_set_id, :ident_iid ], unique: true,
              where: 'repo_id > 0 AND ident_iid IS NOT NULL',
              name: :idx_tickets_repo_type_ident_iid
  end
end
