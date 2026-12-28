# frozen_string_literal: true

class CreateBranchProtectionPolicyMembers < ActiveRecord::Migration[8.1]
  def change
    create_table "branch_protection_policy_members" do |t|
      t.integer "approval_weight", default: 1, null: false
      t.datetime "created_at", null: false
      t.string "permission_type", null: false
      t.bigint "policy_id", null: false
      t.bigint "repo_id", null: false
      t.datetime "updated_at", null: false
      t.bigint "user_id", null: false
      t.index [ "policy_id", "permission_type", "user_id" ], name: "idx_bppm_unique_policy_permission_user", unique: true
      t.index [ "policy_id" ], name: "idx_bppm_policy"
      t.index [ "repo_id", "user_id" ], name: "idx_bppm_repo_user"
      t.index [ "repo_id" ], name: "index_branch_protection_policy_members_on_repo_id"
      t.index [ "user_id" ], name: "index_branch_protection_policy_members_on_user_id"
    end
  end
end
