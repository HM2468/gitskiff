# frozen_string_literal: true

# == Schema Information
#
# Table name: branch_protection_exceptions
#
#  id             :bigint(8)        not null, primary key
#  branch_name    :string           not null
#  exception_type :string           not null
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  policy_id      :bigint(8)        not null
#  repo_id        :bigint(8)        not null
#
# Indexes
#
#  idx_bpe_policy                                 (policy_id)
#  idx_bpe_repo_branch                            (repo_id,branch_name)
#  idx_bpe_unique_repo_policy_branch              (repo_id,policy_id,branch_name) UNIQUE
#  index_branch_protection_exceptions_on_repo_id  (repo_id)
#
# Foreign Keys
#
#  fk_rails_...  (policy_id => branch_protection_policies.id)
#  fk_rails_...  (repo_id => repos.id)
#

class BranchProtectionException < ActiveRecord::Base
  belongs_to :repo
  belongs_to :policy, class_name: 'BranchProtectionPolicy', foreign_key: :policy_id

  enum :exception_type, {
    exclude:     'exclude',
    readonly:    'readonly',
    unprotected: 'unprotected'
  }, prefix: :exception

  validates :branch_name, presence: true, length: { maximum: 255 }
  validates :branch_name, uniqueness: { scope: [ :repo_id, :policy_id ] }
  validate  :branch_name_must_be_exact
  validate  :policy_repo_must_match

  before_validation :set_repo_from_policy
  after_commit :trigger_policy_sync

  private

  def set_repo_from_policy
    self.repo_id ||= policy&.repo_id
  end

  # The branch rows follow the policy's exceptions; sync_repository carries the
  # whole policy (and hands a failed sync to Repos::SyncBranchProtectionJob)
  def trigger_policy_sync
    policy&.sync_repository
  end

  def branch_name_must_be_exact
    return if branch_name.blank?

    if branch_name.include?('*') || branch_name.include?('?')
      errors.add(:branch_name, 'must be an exact branch name, not a pattern')
    end
  end

  def policy_repo_must_match
    return if policy.blank? || repo_id.blank? || policy.repo_id == repo_id
    errors.add(:repo_id, 'must match policy repo')
  end
end
