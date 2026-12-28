# frozen_string_literal: true

class CreateTicketPrioritySets < ActiveRecord::Migration[8.1]
  def change
    create_table "ticket_priority_sets" do |t|
      t.datetime "created_at", null: false
      t.boolean "is_system", default: false, null: false
      t.string "name"
      t.string "name_i18n_key", limit: 128
      t.integer "team_id"
      t.datetime "updated_at", null: false
      t.index [ "name_i18n_key" ], name: "idx_tps_system_i18n_key", unique: true, where: "(team_id IS NULL)"
      t.index [ "team_id", "name" ], name: "idx_tps_team_name", unique: true, where: "(team_id IS NOT NULL)"
      t.index [ "team_id" ], name: "idx_tps_team"
    end
  end
end
