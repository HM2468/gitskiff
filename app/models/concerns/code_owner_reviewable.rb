module CodeOwnerReviewable
  extend ActiveSupport::Concern

  included do
    has_many :assigns, class_name: 'PrReviewer', dependent: :delete_all
    has_many :code_owner_duties, -> { where(pr_reviewers: { role: PrReviewer::REVIEWER }) }, through: :assigns, source: :code_owner_duty
    has_many :code_owner_reviewers, -> { where(pr_reviewers: { role: PrReviewer::REVIEWER }) }, through: :assigns, source: :user
    has_many :code_owner_assigns, -> { joins(:code_owner_duty) }, class_name: 'PrReviewer'
  end

  module ClassMethods
    def code_owner_user_ids_with_cache(pr_id)
      Rails.cache.fetch(code_owner_user_ids_cache_key(pr_id), expires_in: 1.week) do
        pr = PullRequest.find_by(id: pr_id)
        pr&.code_owner_duties&.includes(:assign)&.map { |code_owner| code_owner&.assign&.user_id }&.compact
      end || []
    end

    def code_owner_user_ids_cache_key(pr_id)
      "pr_code_owner_ids:#{pr_id}"
    end
  end

  def code_owners_describe
    code_owner_duties.includes(assign: :user).map(&:to_hash)
  end

  def code_owner_checking?
    !!Rails.cache.fetch(code_owner_lock_key)
  end

  def code_owner_lock_key
    "pr_code_owner_lock.#{id}"
  end

  def code_owner_user_ids_cache_key
    self.class.code_owner_user_ids_cache_key(id)
  end

  def code_owner_user_ids_with_cache
    self.class.code_owner_user_ids_with_cache(id)
  end

  def expire_code_owner_user_ids_cache
    Rails.cache.delete(code_owner_user_ids_cache_key)
  end
end
