# frozen_string_literal: true

class CreateTicketTypes < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_types" do |t|
      t.string "color", limit: 16, default: "#8C92A4", null: false
      t.datetime "created_at", null: false
      t.string "icon", limit: 64
      t.string "ident_prefix", limit: 1
      t.boolean "is_system", default: false, null: false
      t.string "name", limit: 64
      t.string "name_i18n_key", limit: 128
      t.integer "serial"
      t.integer "team_id"
      t.bigint "ticket_priority_set_id", null: false
      t.bigint "ticket_state_set_id", null: false
      t.string "type_name", limit: 64, null: false
      t.datetime "updated_at", null: false
      t.boolean "visible", default: true, null: false
      t.index [ "ident_prefix" ], name: "idx_ticket_types_system_ident_prefix", unique: true, where: "((team_id IS NULL) AND (ident_prefix IS NOT NULL))"
      t.index [ "name_i18n_key" ], name: "idx_field_sets_system_key", unique: true, where: "(team_id IS NULL)"
      t.index [ "team_id", "ident_prefix" ], name: "idx_ticket_types_team_ident_prefix", unique: true, where: "((team_id IS NOT NULL) AND (ident_prefix IS NOT NULL))"
      t.index [ "team_id", "name" ], name: "idx_field_sets_team_name", unique: true, where: "(team_id IS NOT NULL)"
      t.index [ "team_id", "type_name" ], name: "idx_field_sets_team_ticket_type", unique: true, where: "(team_id IS NOT NULL)"
      t.index [ "team_id" ], name: "idx_field_sets_team_id"
      t.index [ "ticket_priority_set_id" ], name: "idx_field_sets_priority_set"
      t.index [ "ticket_state_set_id" ], name: "idx_field_sets_state_set"
      t.index [ "type_name" ], name: "idx_field_sets_system_ticket_type", unique: true, where: "(team_id IS NULL)"
    end
  end
end
