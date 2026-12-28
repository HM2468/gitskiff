# frozen_string_literal: true

class CreatePullRequests < ActiveRecord::Migration[8.1]
  def change
    create_table "pull_requests", id: :serial, comment: "Pull requests" do |t|
      t.integer "author_id"
      t.integer "bits", default: 8, null: false
      t.integer "check_state"
      t.datetime "closed_at", precision: nil
      t.integer "comment_count", default: 0
      t.datetime "created_at", precision: nil
      t.integer "iid"
      t.string "merge_commit_sha"
      t.string "merge_status"
      t.integer "repo_id", null: false
      t.integer "revert_id", default: 0, null: false
      t.string "source_branch", limit: 255, null: false
      t.string "state"
      t.integer "state_int"
      t.string "target_branch", limit: 255, null: false
      t.integer "team_id", default: 0, null: false
      t.string "title"
      t.datetime "updated_at", precision: nil
      t.integer "updated_by_id"
      t.index [ "author_id", "updated_at" ], name: "idx_pr_author_updated"
      t.index [ "created_at" ], name: "idx_pr_created"
      t.index [ "repo_id", "author_id" ], name: "idx_pr_repo_author"
      t.index [ "repo_id", "created_at" ], name: "idx_pr_repo_created"
      t.index [ "repo_id", "iid" ], name: "uq_pr_repo_iid", unique: true
      t.index [ "repo_id", "merge_commit_sha", "state_int" ], name: "idx_pr_repo_merge_commit_sha_state"
      t.index [ "repo_id", "source_branch" ], name: "idx_pr_repo_src_branch"
      t.index [ "repo_id", "state", "source_branch" ], name: "idx_pr_repo_state_src_branch"
      t.index [ "repo_id", "state", "target_branch" ], name: "idx_pr_repo_state_tgt_branch"
      t.index [ "repo_id", "state_int", "closed_at" ], name: "idx_pr_repo_state_closed_at"
      t.index [ "repo_id", "state_int", "created_at" ], name: "idx_pr_repo_state_created"
      t.index [ "repo_id", "state_int", "target_branch", "id" ], name: "idx_pr_repo_state_tgt_branch_id"
      t.index [ "repo_id", "updated_at" ], name: "idx_pr_repo_updated"
      t.index [ "team_id", "repo_id" ], name: "idx_pr_team_repo"
      t.index [ "team_id", "source_branch" ], name: "idx_pr_team_src_branch"
      t.index [ "team_id", "state", "repo_id" ], name: "idx_pr_team_state_repo"
      t.index [ "team_id", "state_int", "created_at" ], name: "idx_pr_team_state_created"
      t.index [ "team_id", "target_branch" ], name: "idx_pr_team_tgt_branch"
    end
  end
end
