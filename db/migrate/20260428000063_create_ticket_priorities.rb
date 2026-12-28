# frozen_string_literal: true

class CreateTicketPriorities < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_priorities" do |t|
      t.string "color", limit: 16, default: "#8C92A4", null: false
      t.datetime "created_at", null: false
      t.boolean "is_system", default: false, null: false
      t.integer "level", null: false
      t.string "name", limit: 64
      t.string "name_i18n_key", limit: 128
      t.integer "serial"
      t.bigint "ticket_priority_set_id", null: false
      t.datetime "updated_at", null: false
      t.index [ "ticket_priority_set_id", "level" ], name: "idx_tp_set_level", unique: true
      t.index [ "ticket_priority_set_id" ], name: "index_ticket_priorities_on_ticket_priority_set_id"
    end
  end
end
