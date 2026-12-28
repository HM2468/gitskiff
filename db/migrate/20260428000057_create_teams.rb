# frozen_string_literal: true

class CreateTeams < ActiveRecord::Migration[8.1]
  def change
    create_table "teams" do |t|
      t.string "address"
      t.string "avatar"
      t.string "complete_name"
      t.string "complete_path", null: false
      t.datetime "created_at", precision: nil, null: false
      t.string "default_locale", limit: 10
      t.integer "default_role_id", default: 0
      t.string "description", default: ""
      t.datetime "last_event_date", precision: nil
      t.string "message_content"
      t.string "name", null: false
      t.string "oauth_scopes"
      t.integer "owner_id", null: false
      t.string "path", null: false
      t.bigint "ticket_priority_set_id", null: false
      t.bigint "ticket_state_set_id", null: false
      t.datetime "updated_at", precision: nil, null: false
      t.integer "webhooks_count", default: 50
      t.index [ "complete_path" ], name: "index_teams_on_complete_path", unique: true
      t.index [ "owner_id" ], name: "index_teams_on_owner_id"
      t.index [ "path" ], name: "index_teams_on_path", unique: true
      t.index [ "ticket_priority_set_id" ], name: "index_teams_on_ticket_priority_set_id"
      t.index [ "ticket_state_set_id" ], name: "index_teams_on_ticket_state_set_id"
    end
  end
end
