# frozen_string_literal: true

# Two columns and one table that nothing reads or writes:
#
#   - wiki_entries.status — an integer with a default of 0, left over from
#     the repository wikis. The knowledge base keeps an entry's life in
#     deleted_at and its visibility in public; there is no status to keep.
#     is_top stays: it is part of the API contract (reserved for pinning,
#     never written).
#   - notify_deliveries.scheduled_at — a delivery is sent when its job runs,
#     nothing ever scheduled one; its index and the pending_send scope that
#     read it had no caller.
#   - phones — the phone-captcha table of the first scaffold, never given a
#     model, with no row in any database.
#
# The backup tables of 2026-12-02 (users_merge_bak_20261202,
# user7_merge_actions_20261202, user7_merge_rows_bak_20261202) are left
# alone on purpose: they are the user's own safety copies.
class DropDeadColumnsAndTables < ActiveRecord::Migration[8.1]
  def up
    remove_column :wiki_entries, :status
    remove_column :notify_deliveries, :scheduled_at
    drop_table :phones
  end

  def down
    # Recreated as 20260428000037 made it (the schema's column order)
    create_table "phones", id: :serial, comment: "User phone numbers" do |t|
      t.string "captcha", limit: 20
      t.datetime "created_at", precision: nil
      t.datetime "expire_time", precision: nil
      t.string "from", limit: 20
      t.string "phone", limit: 20, null: false
      t.integer "state", default: 0
      t.datetime "updated_at", precision: nil
      t.integer "user_id"

      t.index [ "phone", "state" ], name: "idx_phones_phone_state"
      t.index [ "user_id" ], name: "idx_phones_user"
    end

    add_column :notify_deliveries, :scheduled_at, :datetime
    add_index :notify_deliveries, :scheduled_at, name: :idx_notify_delivery_scheduled_at

    add_column :wiki_entries, :status, :integer, default: 0
  end
end
