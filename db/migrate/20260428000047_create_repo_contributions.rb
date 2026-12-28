# frozen_string_literal: true

class CreateRepoContributions < ActiveRecord::Migration[8.1]
  def change
    create_table "repo_contributions", id: :serial do |t|
      t.float "code_percent", limit: 24, null: false
      t.float "code_rank", limit: 24, null: false
      t.float "composite_percent", limit: 24, null: false
      t.float "composite_rank", limit: 24, null: false
      t.datetime "created_at", precision: nil
      t.float "dev_percent", limit: 24, null: false
      t.float "dev_rank", limit: 24, null: false
      t.float "maintenance_percent", limit: 24, null: false
      t.float "maintenance_rank", limit: 24, null: false
      t.bigint "repo_id", null: false
      t.datetime "updated_at", precision: nil
      t.date "updated_date", null: false
      t.bigint "user_id", null: false
      t.index [ "repo_id", "updated_date", "user_id" ], name: "uq_repo_contrib_repo_updated_date_user", unique: true
      t.index [ "repo_id", "user_id", "updated_date" ], name: "idx_repo_contrib_repo_user_updated_date"
    end
  end
end
