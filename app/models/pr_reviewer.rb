# == Schema Information
#
# Table name: pr_reviewers(Pull request reviewers)
#
#  id              :integer          not null, primary key
#  created_at      :datetime
#  updated_at      :datetime
#  pull_request_id :integer          not null
#  repo_id         :integer          default(0), not null
#  user_id         :integer          not null
#
# Indexes
#
#  idx_pr_reviewer_repo     (repo_id)
#  idx_pr_reviewer_user_pr  (user_id,pull_request_id)
#  uq_pr_reviewer_pr_user   (pull_request_id,user_id) UNIQUE
#

# Who reviews a pull request (the assignment, PR x reviewer). The verdict is
# not stored here: it is computed from the reviewer's PrReview rows
# (PrReviewable#review_verdicts). A code owner duty hangs off the row.
class PrReviewer < ActiveRecord::Base
  ForbiddenCancelCodeOwnerReviewer = Class.new(StandardError)
  include CodeOwnerDutyHolder

  belongs_to :pull_request
  belongs_to :repo, required: false
  belongs_to :user

  before_create do
    self.repo_id = pull_request.repo_id if pull_request.present?
  end
  after_create  :touch_pull_request
  after_destroy :touch_pull_request
  after_commit  :on_reviewer_commit

  private

  def touch_pull_request = pull_request.touch

  def on_reviewer_commit
    # The operator is whoever last touched the PR; the reviewer goes in metadata
    event_key = if transaction_include_any_action?([ :create ]) then 'pull_request.reviewer_assigned'
                elsif transaction_include_any_action?([ :destroy ]) then 'pull_request.reviewer_unassigned'
                end
    return unless event_key

    EventBus.publish(event_key, actor: User.find_by(id: pull_request.updated_by_id), subject: pull_request,
                                team: pull_request.team, metadata: { target_user_id: user_id })
  end
end
