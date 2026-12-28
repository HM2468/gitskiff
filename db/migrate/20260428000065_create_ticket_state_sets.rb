# frozen_string_literal: true

class CreateTicketStateSets < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_state_sets" do |t|
      t.datetime "created_at", null: false
      t.boolean "enabled", default: true, null: false
      t.boolean "is_system", default: false, null: false
      t.string "name", limit: 64
      t.string "name_i18n_key", limit: 128
      t.integer "team_id"
      t.datetime "updated_at", null: false
      t.index [ "name_i18n_key" ], name: "idx_state_sets_system_key", unique: true, where: "(team_id IS NULL)"
      t.index [ "team_id", "name" ], name: "idx_state_sets_team_name", unique: true, where: "(team_id IS NOT NULL)"
      t.index [ "team_id", "name_i18n_key" ], name: "idx_state_sets_team_i18n_key", unique: true, where: "(team_id IS NOT NULL)"
      t.index [ "team_id" ], name: "idx_state_sets_team_id"
    end
  end
end
