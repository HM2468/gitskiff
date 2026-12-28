# frozen_string_literal: true

class CreateNotifyPreferences < ActiveRecord::Migration[8.1]
  def change
    create_table "notify_preferences" do |t|
      t.string "channel", null: false
      t.datetime "created_at", null: false
      t.boolean "enabled", default: true, null: false
      t.string "event_key", default: "*", null: false
      t.bigint "scope_id"
      t.string "scope_type", default: "global", null: false
      t.datetime "updated_at", null: false
      t.bigint "user_id", null: false
      t.index [ "user_id", "scope_type", "scope_id", "event_key", "channel" ], name: "idx_notify_preferences_unique", unique: true
      t.index [ "user_id" ], name: "idx_notify_pref_user"
    end
  end
end
