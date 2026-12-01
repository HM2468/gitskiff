# frozen_string_literal: true

# Jira-style ticket idents: "<ticket type's ident_key>-<ident_iid>"
# (ISSUE-123), computed on the model. The random `ident` column goes away
# and the legacy per-repo `iid` becomes `ident_iid`, the number of the ticket
# within its type — counted per team, per repository for repo issues.
#
# Existing tickets are numbered before the column is dropped: oldest first
# within their team / repository and type, so every ticket keeps a stable
# reference. References to the old random idents (`#I7H0M3`) do not resolve
# any more.
class RenameTicketsIidToIdentIid < ActiveRecord::Migration[8.1]
  def up
    rename_column :tickets, :iid, :ident_iid

    say_with_time('numbering existing tickets per team / repository and type') { backfill_ident_iids }

    remove_index :tickets, name: :idx_tickets_repo_iid
    remove_column :tickets, :ident

    # The number is unique within its counting scope; the scope of a team
    # ticket is (team, type), of a repo issue (repository, type)
    add_index :tickets, [ :team_id, :field_set_id, :ident_iid ], unique: true,
              where: 'COALESCE(repo_id, 0) = 0 AND ident_iid IS NOT NULL',
              name: :idx_tickets_team_type_ident_iid
    add_index :tickets, [ :repo_id, :field_set_id, :ident_iid ], unique: true,
              where: 'repo_id > 0 AND ident_iid IS NOT NULL',
              name: :idx_tickets_repo_type_ident_iid
  end

  def down
    remove_index :tickets, name: :idx_tickets_repo_type_ident_iid
    remove_index :tickets, name: :idx_tickets_team_type_ident_iid

    add_column :tickets, :ident, :string, limit: 60
    add_index :tickets, :ident, name: :idx_tickets_ident
    # The old random idents cannot be reconstructed; the computed one is stored instead
    execute <<~SQL
      UPDATE tickets SET ident = ticket_types.ident_key || '-' || tickets.ident_iid
      FROM ticket_types WHERE ticket_types.id = tickets.field_set_id
    SQL

    rename_column :tickets, :ident_iid, :iid
    add_index :tickets, [ :repo_id, :iid ], name: :idx_tickets_repo_iid
  end

  private

  # Rows already carrying a number (the legacy iid) keep it and raise the
  # counter past it; the rest take the next number of their scope in id order.
  def backfill_ident_iids
    counters = Hash.new(0)
    rows = select_rows('SELECT id, team_id, repo_id, field_set_id, ident_iid FROM tickets ORDER BY id')
    rows.each do |id, team_id, repo_id, field_set_id, ident_iid|
      scope = [ repo_id.to_i.positive? ? "repo:#{repo_id}" : "team:#{team_id}", field_set_id ]
      if ident_iid
        counters[scope] = [ counters[scope], ident_iid ].max
        next
      end

      counters[scope] += 1
      execute("UPDATE tickets SET ident_iid = #{counters[scope]} WHERE id = #{id}")
    end
  end
end
