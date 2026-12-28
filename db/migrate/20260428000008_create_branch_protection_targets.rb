# frozen_string_literal: true

class CreateBranchProtectionTargets < ActiveRecord::Migration[8.1]
  def change
    create_table "branch_protection_targets" do |t|
      t.datetime "created_at", null: false
      t.string "normalized_pattern", null: false
      t.string "pattern", null: false
      t.bigint "policy_id", null: false
      t.bigint "repo_id", null: false
      t.string "target_type", null: false
      t.datetime "updated_at", null: false
      t.index [ "policy_id" ], name: "idx_bpt_policy"
      t.index [ "repo_id", "target_type", "normalized_pattern" ], name: "idx_bpt_unique_repo_type_pattern", unique: true
      t.index [ "repo_id", "target_type" ], name: "idx_bpt_repo_type"
      t.index [ "repo_id" ], name: "index_branch_protection_targets_on_repo_id"
    end
  end
end
