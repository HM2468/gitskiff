# frozen_string_literal: true

class CreateLabels < ActiveRecord::Migration[8.1]
  def change
    create_table "labels", id: :serial, comment: "Labels" do |t|
      t.string "color", null: false
      t.datetime "created_at", precision: nil
      t.string "description"
      t.string "name", null: false
      t.integer "repo_id", default: 0, null: false
      t.integer "serial", default: 0
      t.integer "team_id", default: 0, null: false
      t.datetime "updated_at", precision: nil
      t.index [ "repo_id", "description" ], name: "idx_labels_repo_description"
      t.index [ "repo_id", "name" ], name: "idx_labels_repo_name"
      t.index [ "team_id", "description" ], name: "idx_labels_team_description"
      t.index [ "team_id", "name" ], name: "idx_labels_team_name"
    end
  end
end
