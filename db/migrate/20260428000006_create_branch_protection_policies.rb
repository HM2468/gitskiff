# frozen_string_literal: true

class CreateBranchProtectionPolicies < ActiveRecord::Migration[8.1]
  def change
    create_table "branch_protection_policies" do |t|
      t.string "approval_strategy", default: "count", null: false
      t.datetime "created_at", null: false
      t.bigint "created_by_id"
      t.string "merge_permission", default: "admins", null: false
      t.string "name", null: false
      t.string "push_permission", default: "no_one", null: false
      t.bigint "repo_id", null: false
      t.boolean "require_all_conversations_resolved", default: false, null: false
      t.boolean "require_code_owner_review", default: false, null: false
      t.boolean "require_pull_request", default: false, null: false
      t.boolean "require_status_checks", default: false, null: false
      t.integer "required_approval_count", default: 0, null: false
      t.integer "required_approval_score", default: 0, null: false
      t.jsonb "required_status_check_contexts", default: [], null: false
      t.string "state", default: "active", null: false
      t.boolean "strict_status_checks", default: false, null: false
      t.datetime "updated_at", null: false
      t.index [ "created_by_id" ], name: "index_branch_protection_policies_on_created_by_id"
      t.index [ "repo_id", "state" ], name: "idx_bpp_repo_state"
      t.index [ "repo_id" ], name: "index_branch_protection_policies_on_repo_id"
    end
  end
end
