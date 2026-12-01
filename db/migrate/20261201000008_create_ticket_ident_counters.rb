# frozen_string_literal: true

# A ticket number used to be MAX(ident_iid) + 1 of its counting scope, so
# permanently deleting the highest ticket handed its number — and every
# commit link or Markdown reference to it — to the next new ticket. Each
# counting scope (team + type, or personal repository + type) now keeps a
# counter that only grows (Ident.next_ident_iid). Seeded from the current
# maxima; numbers freed before this migration cannot be recovered.
class CreateTicketIdentCounters < ActiveRecord::Migration[8.1]
  def up
    create_table :ticket_ident_counters, comment: 'Last ticket number per counting scope and type' do |t|
      t.string  :scope_type, null: false, limit: 8, comment: 'team or repo'
      t.bigint  :scope_id, null: false
      t.bigint  :field_set_id, null: false
      t.integer :last_iid, null: false, default: 0
      t.timestamps
    end
    add_index :ticket_ident_counters, [ :scope_type, :scope_id, :field_set_id ], unique: true,
              name: :idx_ticket_ident_counters_scope

    execute <<~SQL
      INSERT INTO ticket_ident_counters (scope_type, scope_id, field_set_id, last_iid, created_at, updated_at)
      SELECT 'team', team_id, field_set_id, MAX(ident_iid), NOW(), NOW()
      FROM tickets WHERE team_id > 0 AND ident_iid IS NOT NULL
      GROUP BY team_id, field_set_id
      UNION ALL
      SELECT 'repo', repo_id, field_set_id, MAX(ident_iid), NOW(), NOW()
      FROM tickets WHERE COALESCE(team_id, 0) = 0 AND repo_id > 0 AND ident_iid IS NOT NULL
      GROUP BY repo_id, field_set_id
    SQL
  end

  def down
    drop_table :ticket_ident_counters
  end
end
