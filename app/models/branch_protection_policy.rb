# frozen_string_literal: true

# == Schema Information
#
# Table name: branch_protection_policies
#
#  id                                 :bigint(8)        not null, primary key
#  approval_strategy                  :string           default("count"), not null
#  merge_permission                   :string           default("team_maintainers"), not null
#  mode                               :string           default("standard"), not null
#  name                               :string           not null
#  push_permission                    :string           default("no_one"), not null
#  require_all_conversations_resolved :boolean          default(FALSE), not null
#  require_code_owner_review          :boolean          default(FALSE), not null
#  require_pull_request               :boolean          default(FALSE), not null
#  require_status_checks              :boolean          default(FALSE), not null
#  required_approval_count            :integer          default(0), not null
#  required_approval_score            :integer          default(0), not null
#  required_status_check_contexts     :jsonb            not null
#  state                              :string           default("active"), not null
#  strict_status_checks               :boolean          default(FALSE), not null
#  created_at                         :datetime         not null
#  updated_at                         :datetime         not null
#  created_by_id                      :bigint(8)
#  repo_id                            :bigint(8)        not null
#
# Indexes
#
#  idx_bpp_repo_mode                                  (repo_id,mode)
#  idx_bpp_repo_state                                 (repo_id,state)
#  index_branch_protection_policies_on_created_by_id  (created_by_id)
#  index_branch_protection_policies_on_repo_id        (repo_id)
#
# Foreign Keys
#
#  fk_rails_...  (created_by_id => users.id)
#  fk_rails_...  (repo_id => repos.id)
#

class BranchProtectionPolicy < ActiveRecord::Base
  belongs_to :repo
  belongs_to :created_by, class_name: "User", optional: true

  has_many :targets,   class_name: "BranchProtectionTarget",        foreign_key: :policy_id, dependent: :destroy
  has_many :exceptions, class_name: "BranchProtectionException",    foreign_key: :policy_id, dependent: :destroy
  has_many :members,   class_name: "BranchProtectionPolicyMember",  foreign_key: :policy_id, dependent: :destroy

  enum :state, {
    active:   "active",
    disabled: "disabled"
  }, prefix: :state

  enum :push_permission, {
    no_one:           "no_one",
    owner:            "owner",
    team_maintainers: "team_maintainers",
    team_developers:  "team_developers",
    selected_users:   "selected_users"
  }, prefix: :push

  enum :merge_permission, {
    owner:            "owner",
    team_maintainers: "team_maintainers",
    team_developers:  "team_developers",
    selected_users:   "selected_users"
  }, prefix: :merge

  enum :approval_strategy, {
    count: "count",
    score: "score"
  }, prefix: :approval

  enum :mode, {
    standard: "standard",
    review:   "review"
  }, prefix: :mode

  validates :name, presence: true, length: { maximum: 255 }
  validates :required_approval_count, numericality: { greater_than_or_equal_to: 0 }
  validates :required_approval_score, numericality: { greater_than_or_equal_to: 0 }

  scope :active_policies, -> { state_active }

  # Find the effective policy for a given branch name using priority resolution:
  # exact > prefix (longest first) > glob (by specificity) > default
  def self.resolve_for(repo, branch_name)
    candidates = repo.branch_protection_policies.active_policies
                     .includes(:targets, :exceptions)

    # Check exact targets first
    candidates.each do |policy|
      next unless (t = policy.targets.find { |t| t.target_exact? && t.normalized_pattern == branch_name })
      return policy unless policy.excepted_branch?(branch_name)
    end

    # Prefix targets (longest prefix wins)
    prefix_matches = candidates.flat_map do |policy|
      policy.targets.select(&:target_prefix?).map { |t| [policy, t] }
    end
    prefix_matches.sort_by { |_, t| -t.pattern.length }.each do |policy, _t|
      next unless policy.targets.any? { |t| t.target_prefix? && branch_name.start_with?(t.normalized_pattern) }
      return policy unless policy.excepted_branch?(branch_name)
    end

    # Glob targets
    candidates.each do |policy|
      next unless policy.targets.any? { |t| t.target_glob? && File.fnmatch(t.pattern, branch_name) }
      return policy unless policy.excepted_branch?(branch_name)
    end

    # Default target
    candidates.each do |policy|
      return policy if policy.targets.any?(&:target_default?)
    end

    nil
  end

  def excepted_branch?(branch_name)
    exceptions.any? { |e| e.branch_name == branch_name && e.exception_exclude? }
  end

  def reviewer_members
    members.permission_reviewer
  end

  def maintainer_members
    members.permission_maintainer
  end

  def pusher_members
    members.permission_pusher
  end

  def merger_members
    members.permission_merger
  end

  def bypasser_members
    members.permission_bypasser
  end

  def user_can_push?(user)
    return false if user.blank?
    case push_permission
    when "no_one"          then false
    when "owner"           then user_is_owner?(user)
    when "team_maintainers" then user_is_team_maintainer?(user)
    when "team_developers" then user_is_team_developer?(user)
    when "selected_users"  then pusher_members.exists?(user_id: user.id)
    else false
    end
  end

  def user_can_merge?(user)
    return false if user.blank?
    case merge_permission
    when "owner"           then user_is_owner?(user)
    when "team_maintainers" then user_is_team_maintainer?(user)
    when "team_developers" then user_is_team_developer?(user)
    when "selected_users"  then merger_members.exists?(user_id: user.id)
    else false
    end
  end

  private

  def user_is_owner?(user)
    repo.in_team? ? user.can_admin_repo?(repo) : repo.creator_id == user.id
  end

  def user_is_team_maintainer?(user)
    return false unless repo.in_team?
    role = user.team_role(repo.team)
    role&.can?(:manage, repo) || user.can_admin_repo?(repo)
  end

  def user_is_team_developer?(user)
    return false unless repo.in_team?
    user.can_write_repo?(repo)
  end
end
