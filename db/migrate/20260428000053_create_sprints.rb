# frozen_string_literal: true

class CreateSprints < ActiveRecord::Migration[8.1]
  def change
    create_table "sprints", id: :serial do |t|
      t.datetime "completed_at"
      t.datetime "created_at", null: false
      t.text "description"
      t.date "end_date"
      t.date "start_date"
      t.datetime "started_at"
      t.string "status", default: "planned", null: false
      t.integer "team_id", null: false
      t.string "title", null: false
      t.datetime "updated_at", null: false
      t.index [ "team_id", "start_date" ], name: "index_sprints_on_team_id_and_start_date"
      t.index [ "team_id", "status" ], name: "index_sprints_on_team_id_and_status"
      t.index [ "team_id", "title" ], name: "index_sprints_on_team_id_and_title", unique: true
      t.index [ "team_id" ], name: "index_sprints_on_team_id"
      t.index [ "team_id" ], name: "index_sprints_one_active_per_team", unique: true, where: "((status)::text = 'active'::text)"
    end
  end
end
