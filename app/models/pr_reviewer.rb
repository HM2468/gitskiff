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
  include CodeOwnerAssignable

  REVIEWER = 'reviewer'
  CREATOR  = 'creator'

  MAINTAINER_SCORE = 2
  REVIEWER_SCORE   = 1
  DEFAULT_SCORE    = 0
  SUPPORT_SCORE    = [ MAINTAINER_SCORE, REVIEWER_SCORE, DEFAULT_SCORE ]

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
  after_commit  :expire_reviewer_ids_cache

  include AASM

  aasm column: :result, whiny_transitions: false do
    state :pending, initial: true
    state :approved
    state :rejected
    state :abstained

    event :pass, after: :after_pass do
      transitions from: :pending, to: :approved
    end

    event :reject, after: :after_reject do
      transitions from: :pending, to: :rejected
    end

    event :neutral, after: :after_neutral do
      transitions from: :pending, to: :abstained
    end
  end

  class << self
    def assigns_with_cache(pull_request, role)
      retries ||= 0
      ids = ids_from_cache(pull_request, role, 'id')
      find(ids)
    rescue ActiveRecord::RecordNotFound
      expire_assigns_cache(pull_request.id)
      retry if (retries += 1) < 2
    end

    def assigners_with_cache(pull_request, role)
      retries ||= 0
      ids = ids_from_cache(pull_request, role, 'user_id')
      User.find(ids)
    rescue ActiveRecord::RecordNotFound
      expire_assigns_cache(pull_request.id)
      retry if (retries += 1) < 2
    end

    def ids_from_cache(pull_request, role, field)
      set = pull_request.assign_sets_with_cache
      idx = field == 'id' ? 0 : 1
      set.select { |r| r[2] == role }.map { |r| r[idx] }
    end

    def assigns_cache_key(pull_request_id)
      "pr_#{pull_request_id}_reviewers_cache_key"
    end

    def expire_assigns_cache(pull_request_id, _role = nil)
      Rails.cache.delete(assigns_cache_key(pull_request_id))
    end
  end

  def reviewer? = role == REVIEWER
  def creator?  = role == CREATOR

  alias :assign?  :reviewer?
  alias :review?  :reviewer?

  def pending?   = result == 'pending'
  def accepted?  = result == 'approved'
  def neutral?   = result == 'abstained'
  def rejected?  = result == 'rejected'

  def current_score
    return DEFAULT_SCORE if neutral? || pending?
    return -_score if rejected?
    DEFAULT_SCORE == _score ? REVIEWER_SCORE : _score
  end

  def _score
    code_owner_with_cache? ? MAINTAINER_SCORE : score
  end

  private

  def after_pass
    pull_request.update(updated_by_id: user_id)
    actor = User.find_by(id: user_id)
    score = pull_request.score_strategy? ? self.score : 0
    OperateLogs::Writers.record(
      pull_request, user: actor,
      action: OperateLogs::ActionCode::PR_CHECK_PASS,
      after_change_value: score.to_s, score: score, reviewer_name: actor&.name
    )
    EventBus.publish('pull_request.review_passed', actor: actor, subject: pull_request, team: pull_request.team)
  end

  def after_reject
    return unless pull_request.score_strategy?
    actor = User.find_by(id: user_id)
    OperateLogs::Writers.record(
      pull_request, user: actor,
      action: OperateLogs::ActionCode::PR_CHECK_OVER,
      after_change_value: DEFAULT_SCORE.to_s, score: DEFAULT_SCORE, reviewer_name: actor&.name
    )
  end

  def after_neutral
    return unless pull_request.score_strategy?
    actor = User.find_by(id: user_id)
    OperateLogs::Writers.record(
      pull_request, user: actor,
      action: OperateLogs::ActionCode::PR_CHECK_OVER,
      after_change_value: self.score.to_s, score: self.score, reviewer_name: actor&.name
    )
  end

  def on_reviewer_create  = touch_pr_if_needed
  def on_reviewer_update  = touch_pr_if_needed
  def on_reviewer_destroy = touch_pr_if_needed

  def on_reviewer_commit
    PullRequest.expire_pr_ids_set_cache([ pull_request.repo_id ], role)
    return unless reviewer?
    if transaction_include_any_action?([ :create ])
      EventBus.publish('pull_request.reviewer_assigned', actor: User.find_by(id: user_id), subject: pull_request, team: pull_request.team)
    elsif transaction_include_any_action?([ :destroy ])
      EventBus.publish('pull_request.reviewer_unassigned', actor: User.find_by(id: user_id), subject: pull_request, team: pull_request.team)
    end
  end

  def touch_pr_if_needed
    if transaction_include_any_action?([ :create ]) ||
       transaction_include_any_action?([ :destroy ]) ||
       result_changed?
      pull_request.touch
    end
  end

  def expire_reviewer_ids_cache
    self.class.expire_assigns_cache(pull_request_id)
  end

  def update_pr_review_state
    return unless accepted?
    pr_review = pull_request.reviews_with_state(PrReview.states[:changes_requested], author_id: user_id).first
    pr_review&.update(state: PrReview.states[:outdated])
  end
end
