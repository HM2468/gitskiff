module CodeOwnerReviewable
  extend ActiveSupport::Concern

  included do
    has_many :pr_reviewers, class_name: 'PrReviewer', dependent: :delete_all
    has_many :code_owner_duties, -> { where(pr_reviewers: { role: PrReviewer::REVIEWER }) }, through: :pr_reviewers, source: :code_owner_duty
    has_many :code_owner_reviewers, -> { where(pr_reviewers: { role: PrReviewer::REVIEWER }) }, through: :pr_reviewers, source: :user
    has_many :code_owner_pr_reviewers, -> { joins(:code_owner_duty) }, class_name: 'PrReviewer'
  end

  def code_owners_describe
    code_owner_duties.includes(pr_reviewer: :user).map(&:to_hash)
  end

  # Lock (not a perf cache): set while a CODEOWNERS matching job runs.
  def code_owner_checking?
    !!Rails.cache.fetch(code_owner_lock_key)
  end

  def code_owner_lock_key
    "pr_code_owner_lock.#{id}"
  end

  def code_owner_user_ids
    code_owner_duties.includes(:pr_reviewer).map { |duty| duty.pr_reviewer&.user_id }.compact
  end
end
