# == Schema Information
#
# Table name: pr_reviews(Pull request reviews)
#
#  id              :integer          not null, primary key
#  dismissed_by_id :integer
#  review_head_sha :string
#  root_comment_id :integer
#  state           :string           default("draft"), not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  author_id       :integer          not null
#  pull_request_id :integer          not null
#  repo_id         :integer          not null
#  team_id         :integer          default(0), not null
#
# Indexes
#
#  idx_pr_reviews_author           (author_id)
#  idx_pr_reviews_comment_root_id  (root_comment_id)
#  idx_pr_reviews_pr               (pull_request_id)
#  idx_pr_reviews_pr_author        (pull_request_id,author_id,id)
#  idx_pr_reviews_repo             (repo_id)
#

class PrReview < ActiveRecord::Base
  # One row per submitted review; rows are only ever added, never rewritten.
  # A reviewer's verdict is computed from their rows (PrReviewable#review_verdicts):
  # the latest approved / changes_requested / dismissed row counts, commented
  # rows are plain remarks. A dismissal (by the reviewer or a repo admin) is
  # a row of its own: author_id = the reviewer, dismissed_by_id = who did it.
  # draft is reserved for pending inline comments (not written yet).
  enum :state, {
    draft:             'draft',
    commented:         'commented',
    approved:          'approved',
    changes_requested: 'changes_requested',
    dismissed:         'dismissed'
  }, prefix: true

  VERDICT_STATES = %w[approved changes_requested dismissed].freeze
  SUBMITTED_STATES = %w[commented approved changes_requested dismissed].freeze

  validates :author_id, :pull_request_id, :repo_id, presence: true

  belongs_to :team, optional: true
  belongs_to :pull_request
  belongs_to :repo
  belongs_to :author, class_name: 'User', foreign_key: :author_id
  belongs_to :dismissed_by, class_name: 'User', optional: true
  # The summary: a regular PR comment (mentions, activity and the comment
  # count work as for any comment); the timeline shows it inside the review
  belongs_to :root_comment, class_name: 'Comment', foreign_key: :root_comment_id, optional: true
  has_many :comments, foreign_key: :pr_review_id
  has_one :pr_conversation, class_name: 'PrConversation', as: :resource_object, required: false

  scope :submitted, -> { where(state: SUBMITTED_STATES) }

  after_commit :add_pr_conversation, on: :create
  after_commit :destroy_pr_conversation, on: :destroy
  after_create :update_pr_comment_count

  def self.draft_comment_ids(pull_request, exclude_user = nil)
    drafts = pull_request.pr_reviews.state_draft
    drafts = drafts.where.not(author_id: exclude_user.id) if exclude_user.present?
    Comment.where(pr_review_id: drafts.select(:id)).pluck(:id)
  end

  # Ids of each author's latest verdict row (approved / changes_requested /
  # dismissed); an earlier verdict row of the same author is superseded.
  def self.latest_verdict_ids(pull_request_id)
    where(pull_request_id:, state: VERDICT_STATES)
      .select('DISTINCT ON (author_id) id').order(:author_id, id: :desc).map(&:id)
  end

  def short_head_sha = review_head_sha.to_s.first(7)

  private

  def add_pr_conversation
    PrConversation.create(
      pull_request_id:,
      resource_object_id: id,
      resource_object_type: 'PrReview',
      created_at:,
      updated_at:
    )
  end

  def destroy_pr_conversation
    PrConversation.find_by(resource_object_type: 'PrReview', resource_object_id: id)&.destroy
  end

  # Inline comments of a (future) pending review count once it is submitted
  def update_pr_comment_count
    count = comments.count
    return if count.zero? || pull_request.blank?

    pull_request.update_attribute(:comment_count, pull_request.comment_count + count)
    comments.each { |c| Events::Factory.create_activity(c, Event::COMMENTED, nil, nil) }
  end
end
