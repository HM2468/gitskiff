# frozen_string_literal: true

class CreateAccessLogs < ActiveRecord::Migration[8.1]
  def change
    create_table "access_logs", id: :serial, comment: "Repository access statistics log" do |t|
      t.string "access_type", null: false
      t.datetime "created_at", precision: nil
      t.integer "day", null: false
      t.integer "month", null: false
      t.integer "repo_id", default: 0
      t.integer "team_id", default: 0
      t.datetime "updated_at", precision: nil
      t.integer "user_id", default: 0
      t.integer "year", null: false
      t.index [ "repo_id", "access_type", "created_at", "user_id" ], name: "idx_access_log_repo_type_created_user"
      t.index [ "repo_id", "access_type", "year", "month", "day", "user_id" ], name: "idx_access_log_repo_type_year_month_day_user", unique: true
      t.index [ "team_id", "created_at", "access_type" ], name: "idx_access_log_team_created_type"
    end
  end
end
