# frozen_string_literal: true

# What a merge brought into the target branch, so that it can be reverted:
# the branch tip before the merge, the new commits, and the intent written
# before the branch moves (PullRequests::FinalizeMergeService).
class RecordPrMergedRange < ActiveRecord::Migration[8.1]
  def change
    add_column :pr_infos, :merged_base_sha, :string
    add_column :pr_infos, :merged_commit_shas, :jsonb, default: [], null: false
    add_column :pr_infos, :merge_intent, :jsonb
    add_index :pr_infos, :pull_request_id, where: 'merge_intent IS NOT NULL', name: 'idx_pr_infos_pending_merge'
    add_index :pull_requests, %i[repo_id revert_id], name: 'idx_pr_repo_revert'
  end
end
