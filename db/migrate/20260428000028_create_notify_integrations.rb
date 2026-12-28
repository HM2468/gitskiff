# frozen_string_literal: true

class CreateNotifyIntegrations < ActiveRecord::Migration[8.1]
  def change
    create_table "notify_integrations" do |t|
      t.jsonb "config", default: {}, null: false
      t.datetime "created_at", null: false
      t.bigint "created_by_id"
      t.boolean "enabled", default: true, null: false
      t.jsonb "encrypted_credentials", default: {}, null: false
      t.string "name", null: false
      t.string "provider", null: false
      t.bigint "team_id", null: false
      t.datetime "updated_at", null: false
      t.index [ "team_id", "provider" ], name: "idx_notify_integration_team_provider"
      t.index [ "team_id" ], name: "idx_notify_integration_team"
    end
  end
end
