# frozen_string_literal: true

class CreateTicketFields < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_fields", id: :serial do |t|
      t.datetime "created_at", precision: nil, null: false
      t.string "default_value"
      t.integer "display_width", default: 120
      t.string "field_key", limit: 64
      t.boolean "is_hidden", default: false
      t.boolean "is_required", default: false
      t.boolean "is_system", default: false
      t.string "name"
      t.string "name_i18n_key", limit: 128
      t.text "options"
      t.string "placeholder"
      t.boolean "searchable", default: false, null: false
      t.integer "sort", default: 0
      t.boolean "sortable", default: false, null: false
      t.bigint "ticket_field_set_id", null: false
      t.datetime "updated_at", precision: nil, null: false
      t.string "value_type", limit: 32, default: "text", null: false
      t.index [ "field_key", "ticket_field_set_id" ], name: "idx_fields_key_field_set"
      t.index [ "ticket_field_set_id", "field_key" ], name: "idx_fields_set_key", unique: true, where: "(field_key IS NOT NULL)"
      t.index [ "ticket_field_set_id" ], name: "idx_fields_field_set"
    end
  end
end
