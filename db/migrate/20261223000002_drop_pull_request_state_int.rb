# frozen_string_literal: true

# pull_requests.state_int mirrored the state column as an integer (opened 40,
# reopened 30, merged 20, closed 10) through a before_save callback: two
# records of one value, one of them also ranking a reopened state that nothing
# ever wrote (a reopened pull request is `opened`). The state column carries
# the indexes and the list order itself now. The five state_int indexes move
# to state one for one, except idx_pr_repo_state_tgt_branch_id, which the
# existing idx_pr_repo_state_tgt_branch (repo_id, state, target_branch) already
# covers. A rollback re-creates the mirror from the state column.
class DropPullRequestStateInt < ActiveRecord::Migration[8.1]
  STATE_INT_SQL = <<~SQL.squish
    UPDATE pull_requests SET state_int = CASE state WHEN 'opened' THEN 40 WHEN 'merged' THEN 20 WHEN 'closed' THEN 10 END;
  SQL

  def up
    remove_index :pull_requests, name: :idx_pr_repo_merge_commit_sha_state
    remove_index :pull_requests, name: :idx_pr_repo_state_closed_at
    remove_index :pull_requests, name: :idx_pr_repo_state_created
    remove_index :pull_requests, name: :idx_pr_repo_state_tgt_branch_id
    remove_index :pull_requests, name: :idx_pr_team_state_created
    remove_column :pull_requests, :state_int

    add_index :pull_requests, %i[repo_id merge_commit_sha state], name: :idx_pr_repo_merge_commit_sha_state
    add_index :pull_requests, %i[repo_id state closed_at], name: :idx_pr_repo_state_closed_at
    add_index :pull_requests, %i[repo_id state created_at], name: :idx_pr_repo_state_created
    add_index :pull_requests, %i[team_id state created_at], name: :idx_pr_team_state_created
  end

  def down
    remove_index :pull_requests, name: :idx_pr_repo_merge_commit_sha_state
    remove_index :pull_requests, name: :idx_pr_repo_state_closed_at
    remove_index :pull_requests, name: :idx_pr_repo_state_created
    remove_index :pull_requests, name: :idx_pr_team_state_created

    add_column :pull_requests, :state_int, :integer
    execute STATE_INT_SQL
    add_index :pull_requests, %i[repo_id merge_commit_sha state_int], name: :idx_pr_repo_merge_commit_sha_state
    add_index :pull_requests, %i[repo_id state_int closed_at], name: :idx_pr_repo_state_closed_at
    add_index :pull_requests, %i[repo_id state_int created_at], name: :idx_pr_repo_state_created
    add_index :pull_requests, %i[repo_id state_int target_branch id], name: :idx_pr_repo_state_tgt_branch_id
    add_index :pull_requests, %i[team_id state_int created_at], name: :idx_pr_team_state_created
  end
end
