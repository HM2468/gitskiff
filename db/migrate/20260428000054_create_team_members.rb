# frozen_string_literal: true

class CreateTeamMembers < ActiveRecord::Migration[8.1]
  def change
    create_table "team_members", id: :serial, comment: "Team members" do |t|
      t.boolean "active", default: true
      t.integer "auth_source", default: 0
      t.string "block_message"
      t.string "block_status"
      t.datetime "created_at", precision: nil
      t.datetime "expired_at", precision: nil
      t.integer "insert_type", default: 0, null: false
      t.text "intro"
      t.string "remark"
      t.integer "role_id", default: 0
      t.integer "team_id"
      t.datetime "updated_at", precision: nil
      t.integer "user_id"
      t.index [ "expired_at", "auth_source" ], name: "idx_team_members_expired_at_auth_source"
      t.index [ "team_id", "role_id" ], name: "idx_team_members_team_role_id"
      t.index [ "user_id" ], name: "idx_team_members_user"
    end
  end
end
