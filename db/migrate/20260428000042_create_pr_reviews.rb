# frozen_string_literal: true

class CreatePrReviews < ActiveRecord::Migration[8.1]
  def change
    create_table "pr_reviews", id: :serial, comment: "Pull request reviews" do |t|
      t.integer "author_id", null: false
      t.datetime "commit_date", precision: nil
      t.datetime "created_at", precision: nil, null: false
      t.integer "pull_request_id", null: false
      t.boolean "recheck", default: false
      t.integer "repo_id", null: false
      t.integer "root_comment_id", null: false
      t.string "state", default: "draft", null: false
      t.integer "team_id", default: 0, null: false
      t.datetime "updated_at", precision: nil, null: false
      t.index [ "author_id" ], name: "idx_pr_reviews_author"
      t.index [ "pull_request_id" ], name: "idx_pr_reviews_pr"
      t.index [ "repo_id" ], name: "idx_pr_reviews_repo"
      t.index [ "root_comment_id" ], name: "idx_pr_reviews_comment_root_id"
    end
  end
end
