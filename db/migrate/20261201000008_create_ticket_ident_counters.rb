# frozen_string_literal: true

# A ticket number used to be MAX(ident_iid) + 1 of its counting scope, so
# permanently deleting the highest ticket handed its number — and every
# commit link or Markdown reference to it — to the next new ticket. Each
# counting scope (team + type, or personal repository + type) now keeps a
# counter that only grows (Ident.next_ident_iid), which starts from the
# scope's current maximum the first time it is used.
class CreateTicketIdentCounters < ActiveRecord::Migration[8.1]
  def change
    create_table :ticket_ident_counters, comment: 'Last ticket number per counting scope and type' do |t|
      t.string  :scope_type, null: false, limit: 8, comment: 'team or repo'
      t.bigint  :scope_id, null: false
      t.bigint  :field_set_id, null: false
      t.integer :last_iid, null: false, default: 0
      t.timestamps
    end
    add_index :ticket_ident_counters, [ :scope_type, :scope_id, :field_set_id ], unique: true,
              name: :idx_ticket_ident_counters_scope
  end
end
