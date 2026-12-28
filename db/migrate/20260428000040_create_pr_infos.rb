# frozen_string_literal: true

class CreatePrInfos < ActiveRecord::Migration[8.1]
  def change
    create_table "pr_infos", id: :serial, comment: "Pull request metadata" do |t|
      t.integer "additions"
      t.string "base_commit_sha"
      t.text "body"
      t.integer "commits_count"
      t.datetime "created_at", precision: nil
      t.integer "deletions"
      t.string "head_commit_sha"
      t.integer "pull_request_id"
      t.string "real_size"
      t.text "st_commits"
      t.text "st_diffs"
      t.string "start_commit_sha"
      t.string "state"
      t.datetime "updated_at", precision: nil
      t.text "viewed_diff_files"
      t.index [ "head_commit_sha" ], name: "idx_pr_infos_head_commit_sha"
      t.index [ "pull_request_id" ], name: "uq_pr_infos_pr", unique: true
    end
  end
end
