# frozen_string_literal: true

class CreateComments < ActiveRecord::Migration[8.1]
  def change
    create_table "comments", id: :serial, comment: "Comments (target of the Note -> Comment rename)" do |t|
      t.integer "author_id"
      t.text "body"
      t.string "commit_id"
      t.datetime "created_at", null: false
      t.integer "diff_position_id"
      t.integer "level", default: 0
      t.bigint "parent_id"
      t.bigint "pr_review_id"
      t.integer "repo_id", default: 0
      t.bigint "root_id"
      t.bigint "target_id"
      t.string "target_type"
      t.datetime "updated_at", null: false
      t.integer "updated_by_id"
      t.index [ "commit_id" ], name: "idx_comments_commit_id"
      t.index [ "diff_position_id" ], name: "idx_comments_diff_position_id"
      t.index [ "parent_id" ], name: "idx_comments_parent_id"
      t.index [ "pr_review_id" ], name: "idx_comments_pr_review_id"
      t.index [ "repo_id", "target_type" ], name: "idx_comments_repo_type"
      t.index [ "root_id" ], name: "idx_comments_root_id"
      t.index [ "target_id", "target_type", "updated_at" ], name: "idx_comments_target_updated"
      t.index [ "target_type" ], name: "idx_comments_target_type"
    end
  end
end
