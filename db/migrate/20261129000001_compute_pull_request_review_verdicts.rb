# frozen_string_literal: true

# Pull request review verdicts are computed, never stored
# (docs: PrReviewable#review_verdicts):
# - pr_reviews becomes the one append-only review record: every submitted
#   review is a row stamped with the head it was given against; a dismissal
#   is a row too (dismissed_by_id = who withdrew it).
# - pr_reviewers is only the assignment (PR x reviewer): the stored verdict
#   (result), the dead score column and the creator rows (role) go away —
#   the creator is pull_requests.author_id.
# No production data: nothing is backfilled.
class ComputePullRequestReviewVerdicts < ActiveRecord::Migration[8.1]
  def up
    add_column :pr_reviews, :review_head_sha, :string
    add_column :pr_reviews, :dismissed_by_id, :integer
    remove_column :pr_reviews, :commit_date
    remove_column :pr_reviews, :recheck
    change_column_null :pr_reviews, :root_comment_id, true
    # Latest review per author: DISTINCT ON (author_id) ... ORDER BY id DESC
    add_index :pr_reviews, %i[pull_request_id author_id id], name: :idx_pr_reviews_pr_author

    execute "DELETE FROM pr_reviewers WHERE role = 'creator'"
    remove_index :pr_reviewers, name: :uq_pr_reviewer_pr_user_role
    remove_index :pr_reviewers, name: :idx_pr_reviewer_repo_role
    remove_index :pr_reviewers, name: :idx_pr_reviewer_user_role
    remove_column :pr_reviewers, :result
    remove_column :pr_reviewers, :score
    remove_column :pr_reviewers, :role
    add_index :pr_reviewers, %i[pull_request_id user_id], unique: true, name: :uq_pr_reviewer_pr_user
    add_index :pr_reviewers, :repo_id, name: :idx_pr_reviewer_repo
    change_table_comment :pr_reviewers, from: 'Pull request reviewer and creator records', to: 'Pull request reviewers'
  end

  def down
    change_table_comment :pr_reviewers, from: 'Pull request reviewers', to: 'Pull request reviewer and creator records'
    remove_index :pr_reviewers, name: :idx_pr_reviewer_repo
    remove_index :pr_reviewers, name: :uq_pr_reviewer_pr_user
    add_column :pr_reviewers, :role, :string, limit: 20, null: false, default: 'reviewer'
    change_column_default :pr_reviewers, :role, from: 'reviewer', to: nil
    add_column :pr_reviewers, :score, :integer, null: false, default: 0
    add_column :pr_reviewers, :result, :string, limit: 20, null: false, default: 'pending'
    add_index :pr_reviewers, %i[user_id role], name: :idx_pr_reviewer_user_role
    add_index :pr_reviewers, %i[repo_id role], name: :idx_pr_reviewer_repo_role
    add_index :pr_reviewers, %i[pull_request_id user_id role], unique: true, name: :uq_pr_reviewer_pr_user_role

    remove_index :pr_reviews, name: :idx_pr_reviews_pr_author
    execute 'DELETE FROM pr_reviews WHERE root_comment_id IS NULL'
    change_column_null :pr_reviews, :root_comment_id, false
    add_column :pr_reviews, :recheck, :boolean, default: false
    add_column :pr_reviews, :commit_date, :datetime, precision: nil
    remove_column :pr_reviews, :dismissed_by_id
    remove_column :pr_reviews, :review_head_sha
  end
end
