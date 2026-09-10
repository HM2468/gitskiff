# frozen_string_literal: true

# == Schema Information
#
# Table name: branch_protection_policy_members
#
#  id              :bigint(8)        not null, primary key
#  approval_weight :integer          default(1), not null
#  permission_type :string           not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  policy_id       :bigint(8)        not null
#  repo_id         :bigint(8)        not null
#  user_id         :bigint(8)        not null
#
# Indexes
#
#  idx_bppm_policy                                    (policy_id)
#  idx_bppm_repo_user                                 (repo_id,user_id)
#  idx_bppm_unique_policy_permission_user             (policy_id,permission_type,user_id) UNIQUE
#  index_branch_protection_policy_members_on_repo_id  (repo_id)
#  index_branch_protection_policy_members_on_user_id  (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (policy_id => branch_protection_policies.id)
#  fk_rails_...  (repo_id => repos.id)
#  fk_rails_...  (user_id => users.id)
#

class BranchProtectionPolicyMember < ActiveRecord::Base
  belongs_to :repo
  belongs_to :policy, class_name: 'BranchProtectionPolicy', foreign_key: :policy_id
  belongs_to :user

  enum :permission_type, {
    pusher:     'pusher',
    merger:     'merger',
    reviewer:   'reviewer',
    maintainer: 'maintainer',
    bypasser:   'bypasser'
  }

  validates :approval_weight, numericality: { greater_than_or_equal_to: 1 }
  validates :user_id, uniqueness: { scope: [ :policy_id, :permission_type ] }
  validate  :policy_repo_must_match
  validate  :user_must_be_repo_member

  before_validation :set_repo_from_policy

  private

  def set_repo_from_policy
    self.repo_id ||= policy&.repo_id
  end

  def user_must_be_repo_member
    return if user.blank? || repo.blank?
    return if repo.team_scoped? && repo.team&.member(user)&.active?
    return if !repo.team_scoped? && repo.owner == user

    errors.add(:user, 'must be an active member of the repository owner')
  end

  def policy_repo_must_match
    return if policy.blank? || repo_id.blank? || policy.repo_id == repo_id
    errors.add(:repo_id, 'must match policy repo')
  end
end
