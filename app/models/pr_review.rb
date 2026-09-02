# == Schema Information
#
# Table name: pr_reviews(Pull request reviews)
#
#  id              :integer          not null, primary key
#  commit_date     :datetime
#  recheck         :boolean          default(FALSE)
#  state           :string           default("draft"), not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  author_id       :integer          not null
#  note_root_id    :integer          not null
#  pull_request_id :integer          not null
#  repo_id         :integer          not null
#  team_id         :integer          default(0), not null
#
# Indexes
#
#  idx_pr_reviews_author        (author_id)
#  idx_pr_reviews_note_root_id  (note_root_id)
#  idx_pr_reviews_pr            (pull_request_id)
#  idx_pr_reviews_repo          (repo_id)
#

class PrReview < ActiveRecord::Base
  enum :state, {
    draft:             'draft',
    commented:         'commented',
    approved:          'approved',
    changes_requested: 'changes_requested',
    outdated:          'outdated'
  }, prefix: true

  STATE_OPTIONS = %w[commented approved changes_requested].freeze

  validates :author_id, :pull_request_id, :repo_id, :note_root_id, presence: true

  belongs_to :team
  belongs_to :pull_request
  belongs_to :repo
  belongs_to :author, class_name: 'User', foreign_key: :author_id
  # note_root_id column name is unchanged (renaming it is out of scope for
  # this phase), but it now points at comments.id for PR reviews — the
  # Note-based associations below are kept for any caller still on the old
  # Note side; comments/root_comment are the PR-comment-migration path.
  belongs_to :note_root, class_name: 'Note', foreign_key: :note_root_id, optional: true
  belongs_to :root_comment, class_name: 'Comment', foreign_key: :note_root_id, optional: true
  has_many :notes, foreign_key: :pr_review_id
  has_many :comments, foreign_key: :pr_review_id
  has_one :pr_conversation, class_name: 'PrConversation', as: :resource_object, required: false

  scope :sort_by_self, ->(user) { order("case pr_reviews.author_id when #{user&.id || -1} then 1 else 2 end") }

  after_commit :add_pr_conversation, on: :create
  after_commit :sync_pr_conversation, on: :update
  after_commit :destroy_pr_conversation, on: :destroy
  after_commit :expire_review_ids_cache
  after_update :update_pr_comment_count, if: :state_changed?

  def self.draft_note_ids(pull_request, exclude_user = nil)
    draft_reviews = pull_request.reviews_with_state(states[:draft])
    draft_reviews = draft_reviews.reject { |r| r.author_id == exclude_user.id } if exclude_user.present?
    review_ids = draft_reviews.map(&:id)
    return [] if review_ids.empty?

    Note.where(pr_review_id: review_ids).pluck(:id)
  end

  def self.draft_comment_ids(pull_request, exclude_user = nil)
    draft_reviews = pull_request.reviews_with_state(states[:draft])
    draft_reviews = draft_reviews.reject { |r| r.author_id == exclude_user.id } if exclude_user.present?
    review_ids = draft_reviews.map(&:id)
    return [] if review_ids.empty?

    Comment.where(pr_review_id: review_ids).pluck(:id)
  end

  def self.review_with_caches(pull_request)
    exception_cb = proc { |_| expire_reviews_cache(pull_request&.id) }
    Retryable.retryable(exception_cb:, on: [ ::ActiveRecord::RecordNotFound ]) do
      PrReview.find(review_ids_with_caches(pull_request))
    end
  end

  def self.review_ids_with_caches(pull_request)
    Rails.cache.fetch(CacheKey.pr_reviews(pull_request.id), expires_in: 1.hour) do
      pull_request.pr_reviews.pluck(:id)
    end
  end

  def self.expire_reviews_cache(pull_request_id)
    Rails.cache.delete(CacheKey.pr_reviews(pull_request_id))
  end

  # TODO cache
  def diff_positions
    dp_ids = comments.where.not(id: note_root_id).pluck(:diff_position_id).uniq
    DiffPosition.where(id: dp_ids)
  end

  def pr_conversation_state
    state_draft? ? 0 : 1
  end

  private

  def add_pr_conversation
    PrConversation.create(
      pull_request_id:,
      owner_id: author_id,
      resource_object_id: id,
      resource_object_type: 'PrReview',
      public_state: pr_conversation_state,
      created_at:,
      updated_at:
    )
  end

  def sync_pr_conversation
    pr_conversation&.update(public_state: pr_conversation_state)
  end

  def destroy_pr_conversation
    PrConversation.find_by(resource_object_type: 'PrReview', resource_object_id: id)&.destroy
  end

  def expire_review_ids_cache
    self.class.expire_reviews_cache(pull_request_id)
  end

  def update_pr_comment_count
    return if state_outdated?
    return unless pull_request.present? && root_comment.present?

    pull_request.update_attribute(:noteable_count, pull_request.noteable_count + comments.count)
    comments.each { |c| Events::Factory.create_activity(c, Event::COMMENTED, nil, nil) }
  end
end
