# == Schema Information
#
# Table name: pr_reviewers(Pull request reviewer and creator records)
#
#  id              :integer          not null, primary key
#  result          :string(20)       default("pending"), not null
#  role            :string(20)       not null
#  score           :integer          default(0), not null
#  created_at      :datetime
#  updated_at      :datetime
#  pull_request_id :integer          not null
#  repo_id         :integer          default(0), not null
#  user_id         :integer          not null
#
# Indexes
#
#  idx_pr_reviewer_repo_role    (repo_id,role)
#  idx_pr_reviewer_user_pr      (user_id,pull_request_id)
#  idx_pr_reviewer_user_role    (user_id,role)
#  uq_pr_reviewer_pr_user_role  (pull_request_id,user_id,role) UNIQUE
#

class PrReviewer < ActiveRecord::Base
  ForbiddenCancelCodeOwnerReviewer = Class.new(StandardError)
  include CodeOwnerDutyHolder

  REVIEWER = 'reviewer'
  CREATOR  = 'creator'

  belongs_to :pull_request
  belongs_to :repo, required: false
  belongs_to :user

  enum :role, {
    reviewer: REVIEWER,
    creator:  CREATOR
  }, validate: true

  enum :result, {
    pending:   'pending',
    approved:  'approved',
    rejected:  'rejected',
    abstained: 'abstained'
  }, prefix: :result, validate: true

  scope :reviewers,    -> { where(role: REVIEWER) }
  scope :creators,     -> { where(role: CREATOR) }
  scope :pendings,     -> { where(result: 'pending') }
  scope :accepts,      -> { where(result: 'approved') }
  scope :sort_by_self, ->(user) { order("case pr_reviewers.user_id when #{user&.id || -1} then 1 else 2 end") }

  before_create do
    self.repo_id = pull_request.repo_id if pull_request.present?
  end
  after_update  :update_pr_review_state, if: :result_changed?
  after_create  :on_reviewer_create
  after_update  :on_reviewer_update
  after_destroy :on_reviewer_destroy
  after_commit  :on_reviewer_commit

  include AASM

  aasm column: :result, whiny_transitions: false do
    state :pending, initial: true
    state :approved
    state :rejected
    state :abstained

    event :pass, after: :after_pass do
      transitions from: :pending, to: :approved
    end

    event :reject do
      transitions from: :pending, to: :rejected
    end

    event :neutral do
      transitions from: :pending, to: :abstained
    end
  end


  def reviewer? = role == REVIEWER
  def creator?  = role == CREATOR

  def pending?   = result == 'pending'
  def accepted?  = result == 'approved'
  def neutral?   = result == 'abstained'
  def rejected?  = result == 'rejected'

  private

  def after_pass
    pull_request.update(updated_by_id: user_id)
    actor = User.find_by(id: user_id)
    OperateLogs::Writers.record(
      pull_request, user: actor,
      action: OperateLogs::ActionCode::PR_CHECK_PASS,
      reviewer_name: actor&.name
    )
    EventBus.publish('pull_request.review_passed', actor:, subject: pull_request, team: pull_request.team)
  end

  def on_reviewer_create  = touch_pr_if_needed
  def on_reviewer_update  = touch_pr_if_needed
  def on_reviewer_destroy = touch_pr_if_needed

  def on_reviewer_commit
    return unless reviewer?
    # The operator is whoever last touched the PR; the reviewer goes in metadata
    event_key = if transaction_include_any_action?([ :create ]) then 'pull_request.reviewer_assigned'
                elsif transaction_include_any_action?([ :destroy ]) then 'pull_request.reviewer_unassigned'
                end
    return unless event_key

    EventBus.publish(event_key, actor: User.find_by(id: pull_request.updated_by_id), subject: pull_request,
                                team: pull_request.team, metadata: { target_user_id: user_id })
  end

  def touch_pr_if_needed
    if transaction_include_any_action?([ :create ]) ||
       transaction_include_any_action?([ :destroy ]) ||
       result_changed?
      pull_request.touch
    end
  end

  def update_pr_review_state
    return unless accepted?
    pr_review = pull_request.reviews_with_state(PrReview.states[:changes_requested], author_id: user_id).first
    pr_review&.update(state: PrReview.states[:outdated])
  end
end
