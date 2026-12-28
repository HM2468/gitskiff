# frozen_string_literal: true

class CreateNotifyEvents < ActiveRecord::Migration[8.1]
  def change
    create_table "notify_events" do |t|
      t.bigint "actor_id"
      t.string "actor_type"
      t.datetime "created_at", null: false
      t.string "event_key", null: false
      t.jsonb "metadata", default: {}, null: false
      t.datetime "occurred_at", null: false
      t.bigint "repo_id"
      t.jsonb "snapshot"
      t.bigint "sprint_id"
      t.integer "status", default: 0, null: false
      t.string "subject_id"
      t.string "subject_type"
      t.bigint "team_id"
      t.datetime "updated_at", null: false
      t.index [ "actor_type", "actor_id" ], name: "idx_notify_event_actor_type_actor"
      t.index [ "event_key" ], name: "idx_notify_event_event_key"
      t.index [ "occurred_at" ], name: "idx_notify_event_occurred_at"
      t.index [ "repo_id" ], name: "idx_notify_event_repo"
      t.index [ "subject_type", "subject_id" ], name: "idx_notify_event_subj_type_subj"
      t.index [ "team_id" ], name: "idx_notify_event_team"
    end
  end
end
