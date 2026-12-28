# frozen_string_literal: true

class CreateWebHooks < ActiveRecord::Migration[8.1]
  def change
    create_table "web_hooks" do |t|
      t.boolean "active", default: true, null: false
      t.jsonb "auth_config", default: {}, null: false
      t.string "auth_header", limit: 128
      t.text "auth_secret"
      t.string "auth_type", limit: 32, default: "none", null: false
      t.integer "consecutive_failures", default: 0, null: false
      t.datetime "created_at", null: false
      t.integer "creator_id"
      t.text "custom_headers"
      t.text "description"
      t.datetime "disabled_at"
      t.jsonb "event_filter", default: {}, null: false
      t.text "event_keys", default: [], null: false, array: true
      t.string "hook_type", limit: 16, default: "system", null: false
      t.integer "repo_id"
      t.integer "team_id", null: false
      t.string "title", limit: 128
      t.datetime "updated_at", null: false
      t.text "url", null: false
      t.index [ "creator_id" ], name: "idx_web_hooks_creator"
      t.index [ "event_keys" ], name: "idx_web_hooks_event_keys", using: :gin
      t.index [ "hook_type" ], name: "idx_web_hooks_hook_type"
      t.index [ "repo_id" ], name: "idx_web_hooks_repo"
      t.index [ "team_id" ], name: "idx_web_hooks_team"
    end
  end
end
