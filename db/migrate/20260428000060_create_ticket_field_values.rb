# frozen_string_literal: true

class CreateTicketFieldValues < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_field_values", comment: "Ticket custom field values" do |t|
      t.datetime "created_at", null: false
      t.integer "field_id", null: false
      t.integer "ticket_id", null: false
      t.datetime "updated_at", null: false
      t.boolean "value_bool"
      t.datetime "value_dt"
      t.integer "value_int"
      t.bigint "value_ints", default: [], array: true
      t.decimal "value_num"
      t.text "value_text"
      t.index [ "field_id", "value_bool", "ticket_id" ], name: "idx_fv_field_bool_ticket"
      t.index [ "field_id", "value_dt", "ticket_id" ], name: "idx_fv_field_dt_ticket"
      t.index [ "field_id", "value_dt" ], name: "idx_fv_dt"
      t.index [ "field_id", "value_int", "ticket_id" ], name: "idx_fv_field_int_ticket"
      t.index [ "field_id", "value_int" ], name: "idx_fv_int"
      t.index [ "field_id", "value_num", "ticket_id" ], name: "idx_fv_field_num_ticket"
      t.index [ "field_id", "value_num" ], name: "idx_fv_num"
      t.index [ "ticket_id", "field_id" ], name: "idx_fv_unique", unique: true
      t.index [ "ticket_id" ], name: "idx_fv_ticket"
      t.index [ "value_ints" ], name: "idx_fv_ints", using: :gin
    end
  end
end
