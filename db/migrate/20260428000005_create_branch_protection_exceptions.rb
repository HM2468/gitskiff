# frozen_string_literal: true

class CreateBranchProtectionExceptions < ActiveRecord::Migration[8.1]
  def change
    create_table "branch_protection_exceptions" do |t|
      t.string "branch_name", null: false
      t.datetime "created_at", null: false
      t.string "exception_type", null: false
      t.bigint "policy_id", null: false
      t.bigint "repo_id", null: false
      t.datetime "updated_at", null: false
      t.index [ "policy_id" ], name: "idx_bpe_policy"
      t.index [ "repo_id", "branch_name" ], name: "idx_bpe_repo_branch"
      t.index [ "repo_id", "policy_id", "branch_name" ], name: "idx_bpe_unique_repo_policy_branch", unique: true
      t.index [ "repo_id" ], name: "index_branch_protection_exceptions_on_repo_id"
    end
  end
end
