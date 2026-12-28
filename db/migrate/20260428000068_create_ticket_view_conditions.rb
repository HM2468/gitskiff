# frozen_string_literal: true

class CreateTicketViewConditions < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_view_conditions" do |t|
      t.string "comparator"
      t.datetime "created_at", null: false
      t.integer "field_id", default: 0
      t.string "field_type", default: ""
      t.string "logic", default: "and", null: false
      t.string "property", null: false
      t.integer "ticket_view_id", null: false
      t.datetime "updated_at", null: false
      t.string "value"
      t.index [ "ticket_view_id", "property", "comparator", "value", "field_id" ], name: "idx_tvc_uniqueness", unique: true
      t.index [ "ticket_view_id" ], name: "idx_ticket_view_cond_view"
    end
  end
end
