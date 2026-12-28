# frozen_string_literal: true

class CreateBranches < ActiveRecord::Migration[8.1]
  def change
    create_table "branches", id: :serial, comment: "Branches" do |t|
      t.integer "commit_author_id"
      t.string "commit_sha", limit: 40, null: false
      t.datetime "committed_date", precision: nil, null: false
      t.datetime "created_at", precision: nil, null: false
      t.datetime "deleted_at", precision: nil
      t.string "name", limit: 255, null: false
      t.string "protection_source", default: "none", null: false
      t.string "protection_state", default: "none", null: false
      t.string "remark"
      t.integer "repo_id", null: false
      t.datetime "updated_at", precision: nil, null: false
      t.integer "user_id"
      t.index [ "repo_id", "committed_date" ], name: "idx_branches_repo_committed"
      t.index [ "repo_id", "deleted_at" ], name: "idx_branches_repo_deleted"
      t.index [ "repo_id", "name", "commit_sha" ], name: "branches_repo_id_name_commit_sha_uindex", unique: true
      t.index [ "repo_id", "protection_source" ], name: "idx_branches_repo_protection_source"
      t.index [ "repo_id", "protection_state" ], name: "idx_branches_repo_protection_state"
      t.index [ "repo_id", "updated_at" ], name: "idx_branches_repo_updated"
      t.index [ "repo_id", "user_id" ], name: "idx_branches_repo_user"
    end
  end
end
