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
#  index_pr_reviews_on_author_id        (author_id)
#  index_pr_reviews_on_note_root_id     (note_root_id)
#  index_pr_reviews_on_pull_request_id  (pull_request_id)
#  index_pr_reviews_on_repo_id          (repo_id)
#

class PrReview < ActiveRecord::Base
  include HasPrReviewConversation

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
  belongs_to :note_root, class_name: 'Note', foreign_key: :note_root_id

  scope :sort_by_self, ->(user) { order("case pr_reviews.author_id when #{user&.id || -1} then 1 else 2 end") }

  after_commit :clear_note_root, on: :destroy
  after_update :update_pr_note_count, if: :state_changed?
  after_commit :expire_review_ids_cache

  def self.draft_note_ids(pull_request, exclude_user = nil)
    note_root_ids_select = pull_request.reviews_with_state(states[:draft])
    note_root_ids_select = note_root_ids_select.select { |review| review.author_id != exclude_user.id } if exclude_user.present?
    note_root_ids = note_root_ids_select.map(&:note_root_id)
    return [] unless note_root_ids.present?
    where_sql = Note.where(id: note_root_ids).arel.constraints.reduce.to_sql
    where_sql << ' OR ' << Note.where(ancestry: note_root_ids).arel.constraints.reduce.to_sql
    note_root_ids.each { |id| where_sql << " OR \"notes\".\"ancestry\" LIKE '#{id}/%'" }
    Note.where(where_sql).pluck(:id)
  end

  # TODO cache
  def diff_positions
    dp_ids = note_root.children.pluck(:diff_position_id).uniq
    DiffPosition.where(id: dp_ids)
  end

  class << self
    def review_with_caches(pull_request)
      exception_cb = proc { |_| expire_reviews_cache(pull_request&.id) }
      Retryable.retryable(exception_cb:, on: [ ::ActiveRecord::RecordNotFound ]) do
        ids = review_ids_with_caches(pull_request)
        PrReview.find(ids)
      end
    end

    def review_ids_with_caches(pull_request)
      Rails.cache.fetch(CacheKey.review_cache_key(pull_request.id), expires_in: 1.hour) do
        pull_request.pr_reviews.pluck(:id)
      end
    end

    def expire_reviews_cache(pull_request_id)
      Rails.cache.delete(CacheKey.review_cache_key(pull_request_id))
    end
  end

  def expire_review_ids_cache
    self.class.expire_reviews_cache(pull_request_id)
  end

  private

  def clear_note_root
    root = self.note_root.reload rescue nil
    root.destroy if root.present?
  end

  def update_pr_note_count
    return if state_outdated?
    if pull_request.present? && note_root.present?
      pull_request.update_attribute(:noteable_count, pull_request.noteable_count + note_root.subtree_ids.count)
      note_root.subtree.each { |note| Events::Factory.create_activity(note, Event::COMMENTED, nil, nil) }
    end
  end
end
