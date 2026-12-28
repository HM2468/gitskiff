# frozen_string_literal: true

class CreateTeamRoles < ActiveRecord::Migration[8.1]
  def change
    create_table "team_roles", id: :serial do |t|
      t.datetime "created_at", precision: nil
      t.text "description"
      t.string "ident", default: "custom_role"
      t.string "name"
      t.bigint "permissions_1", default: 0, null: false
      t.bigint "permissions_2", default: 0, null: false
      t.boolean "system_default", default: false
      t.integer "team_id"
      t.datetime "updated_at", precision: nil
      t.index [ "ident" ], name: "idx_team_roles_system_ident", unique: true, where: "(team_id IS NULL)"
      t.index [ "team_id", "name" ], name: "idx_team_roles_team_name"
    end
  end
end
