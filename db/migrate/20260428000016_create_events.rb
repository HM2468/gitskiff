# frozen_string_literal: true

class CreateEvents < ActiveRecord::Migration[8.1]
  def change
    create_table "events", id: :serial, comment: "Activity events" do |t|
      t.integer "action"
      t.integer "author_id"
      t.datetime "created_at", precision: nil
      t.boolean "public", default: true
      t.integer "repo_id", default: 0
      t.integer "target_id"
      t.string "target_type"
      t.integer "team_id", default: 0
      t.string "title"
      t.datetime "updated_at", precision: nil
      t.index [ "author_id", "created_at", "public" ], name: "idx_events_author_created_public"
      t.index [ "author_id", "public", "created_at" ], name: "idx_events_author_public_created"
      t.index [ "created_at" ], name: "idx_events_created"
      t.index [ "repo_id", "created_at", "action" ], name: "idx_events_repo_created_action"
      t.index [ "repo_id", "public" ], name: "idx_events_repo_public"
      t.index [ "target_id", "target_type" ], name: "idx_events_tid_ttype"
      t.index [ "team_id", "created_at" ], name: "idx_events_team_created"
    end
  end
end
