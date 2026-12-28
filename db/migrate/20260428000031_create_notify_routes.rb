# frozen_string_literal: true

class CreateNotifyRoutes < ActiveRecord::Migration[8.1]
  def change
    create_table "notify_routes" do |t|
      t.jsonb "config", default: {}, null: false
      t.datetime "created_at", null: false
      t.boolean "enabled", default: true, null: false
      t.string "event_key", null: false
      t.bigint "notify_integration_id", null: false
      t.datetime "updated_at", null: false
      t.index [ "notify_integration_id", "event_key" ], name: "idx_notify_routes_unique", unique: true
      t.index [ "notify_integration_id" ], name: "idx_notify_routes_integration"
    end
  end
end
