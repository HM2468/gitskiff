# frozen_string_literal: true

class CreatePrReviewers < ActiveRecord::Migration[8.1]
  def change
    create_table "pr_reviewers", id: :serial, comment: "Pull request reviewer and creator records" do |t|
      t.datetime "created_at", precision: nil
      t.integer "pull_request_id", null: false
      t.integer "repo_id", default: 0, null: false
      t.string "result", limit: 20, default: "pending", null: false
      t.string "role", limit: 20, null: false
      t.integer "score", default: 0, null: false
      t.datetime "updated_at", precision: nil
      t.integer "user_id", null: false
      t.index [ "pull_request_id", "user_id", "role" ], name: "uq_pr_reviewer_pr_user_role", unique: true
      t.index [ "repo_id", "role" ], name: "idx_pr_reviewer_repo_role"
      t.index [ "user_id", "pull_request_id" ], name: "idx_pr_reviewer_user_pr"
      t.index [ "user_id", "role" ], name: "idx_pr_reviewer_user_role"
    end
  end
end
