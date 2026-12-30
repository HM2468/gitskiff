# frozen_string_literal: true

# == Schema Information
#
# Table name: branch_protection_policies
#
#  id                                 :bigint(8)        not null, primary key
#  approval_strategy                  :string           default("count"), not null
#  merge_permission                   :string           default("admins"), not null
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
#  status_check_rules                 :jsonb            not null
#  strict_status_checks               :boolean          default(FALSE), not null
#  created_at                         :datetime         not null
#  updated_at                         :datetime         not null
#  created_by_id                      :bigint(8)
#  repo_id                            :bigint(8)        not null
#
# Indexes
#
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
  include JsonbFields

  jsonb_fields :status_check_rules, PullRequests::GateRules::SCHEMA, accessors: false

  belongs_to :repo
  belongs_to :created_by, class_name: 'User', optional: true

  has_many :targets,   class_name: 'BranchProtectionTarget',        foreign_key: :policy_id, dependent: :destroy, inverse_of: :policy
  has_many :exceptions, class_name: 'BranchProtectionException',    foreign_key: :policy_id, dependent: :destroy, inverse_of: :policy
  has_many :members,   class_name: 'BranchProtectionPolicyMember',  foreign_key: :policy_id, dependent: :destroy, inverse_of: :policy

  # active: the policy matches its targets (resolve_for / protection_state_for
  # read active_policies only). disabled: it protects nothing while it keeps
  # its targets, exceptions and members; activating it protects them again.
  # The moves are activate! / disable! below — the enum's own state_active! /
  # state_disabled! are the same update under another name, use the moves.
  enum :state, {
    active:   'active',
    disabled: 'disabled'
  }, prefix: :state

  # Permission tiers map to RepoMember access level thresholds:
  # owner >= OWNER(50), admins >= ADMIN(40), maintainers >= MAINTAINER(30), developers >= DEVELOPER(20).
  enum :push_permission, {
    no_one:         'no_one',
    owner:          'owner',
    admins:         'admins',
    maintainers:    'maintainers',
    developers:     'developers',
    selected_users: 'selected_users'
  }, prefix: :push

  enum :merge_permission, {
    owner:          'owner',
    admins:         'admins',
    maintainers:    'maintainers',
    developers:     'developers',
    selected_users: 'selected_users'
  }, prefix: :merge

  # Approval is count-based only; the legacy score strategy was removed.
  # approval_strategy / required_approval_score columns remain in the schema
  # but are no longer read.
  validates :name, presence: true, length: { maximum: 255 }
  validates :required_approval_count, numericality: { greater_than_or_equal_to: 0 }
  # The enum refuses a value outside the vocabulary on assignment; this one
  # refuses a missing one (the settings form posts the state with every save)
  validates :state, presence: true
  # "Require status checks" without a check would gate nothing. Only when the
  # gate is being changed, so switching an older policy on or off still works.
  validate :required_checks_chosen,
           if: -> { require_status_checks && (require_status_checks_changed? || status_check_rules_changed?) }

  scope :active_policies, -> { state_active }

  after_commit :sync_repository

  # The two moves of the state. The settings page's switch (the state-only
  # toggle) is the one caller; the full form assigns the state with the other
  # attributes. Each save carries the policy to the branch rows and the open
  # pull requests (sync_repository).
  def activate!
    update!(state: :active)
  end

  def disable!
    update!(state: :disabled)
  end

  # Find the effective policy for a given branch name using priority resolution:
  # exact > prefix (longest first) > glob (by specificity) > default.
  # Excluded/unprotected exceptions skip the policy and continue to the next match.
  def self.resolve_for(repo, branch_name)
    sorted_matching_targets(repo, branch_name).each do |policy, _target|
      exception = policy.exception_for(branch_name)
      return nil if exception&.exception_unprotected?
      next if exception&.exception_exclude?
      return policy
    end

    nil
  end

  def self.protection_state_for(repo, branch_name)
    sorted_matching_targets(repo, branch_name).each do |policy, _target|
      exception = policy.exception_for(branch_name)
      return 'readonly' if exception&.exception_readonly?
      return 'none' if exception&.exception_unprotected?
      next if exception&.exception_exclude?
      return 'protected'
    end

    'none'
  end

  def self.sorted_matching_targets(repo, branch_name)
    branch_name = branch_name.to_s
    repo.branch_protection_policies.active_policies
        .includes(:targets, :exceptions)
        .flat_map { |policy| policy.targets.select { |target| target.matches?(branch_name) }.map { |target| [ policy, target ] } }
        .sort_by { |_policy, target| target.sort_key }
  end

  def exception_for(branch_name)
    exceptions.find { |exception| exception.branch_name == branch_name }
  end

  def reviewer_members
    members.reviewer
  end

  def maintainer_members
    members.maintainer
  end

  def pusher_members
    members.pusher
  end

  def merger_members
    members.merger
  end

  def bypasser_members
    members.bypasser
  end

  PERMISSION_LEVEL_THRESHOLDS = {
    'owner'       => RepoMember::OWNER,
    'admins'      => RepoMember::ADMIN,
    'maintainers' => RepoMember::MAINTAINER,
    'developers'  => RepoMember::DEVELOPER
  }.freeze

  def user_can_push?(user)
    return false if user.blank?
    case push_permission
    when 'no_one'         then false
    when 'selected_users' then pusher_members.exists?(user_id: user.id)
    else meets_level_threshold?(user, push_permission)
    end
  end

  def user_can_merge?(user)
    return false if user.blank?
    case merge_permission
    when 'selected_users' then merger_members.exists?(user_id: user.id)
    else meets_level_threshold?(user, merge_permission)
    end
  end

  # Carries the policies of a repository to its rows: every branch row's
  # protection_state is re-derived from the active policies, and the open
  # pull requests' cached check_state follows a changed requirement. Written
  # by the after_commit of every saved policy and repeated by
  # Repos::SyncBranchProtectionJob; idempotent — only rows that differ are
  # written.
  def self.sync_repository(repo)
    sync_branch_protection_states(repo)
    sync_open_pull_requests(repo)
  end

  # Branches that now match an active policy → protected / readonly (policy
  # source). Branches that no longer match any policy and were policy-sourced
  # → none. A branch a user protected by hand is left alone.
  def self.sync_branch_protection_states(repo)
    repo.branches.without_deleted.each do |branch|
      next if branch.protection_source_manual?

      case protection_state_for(repo, branch.name)
      when 'protected'
        branch.set_protected_by_policy unless branch.protection_protected? && branch.protection_source_policy?
      when 'readonly'
        branch.set_readonly_by_policy unless branch.protection_readonly? && branch.protection_source_policy?
      else
        branch.set_to_normal if branch.protection_source_policy?
      end
    end
  end

  # The open pull requests' check_state snapshots the requirement; a policy
  # changed, toggled or destroyed would otherwise leave it stale.
  def self.sync_open_pull_requests(repo)
    repo.pull_requests.opened.find_each(&:refresh_check_state!)
  end

  # After any create / update / destroy of a policy (a toggle included), carry
  # the change to the branch rows and the open pull requests — in the request,
  # so the settings page shows the result at once. When that fails, the rows
  # are not left stale until the next policy change: the job repeats the sync
  # with Sidekiq's retries behind it.
  def sync_repository
    self.class.sync_repository(repo)
  rescue => e
    Gitskiff::AppLogger.error("BranchProtectionPolicy#sync_repository error: #{e.message}")
    Repos::SyncBranchProtectionJob.perform_later(repo_id)
  end

  private

  def required_checks_chosen
    return if Array(status_check_rules.to_h['required_checks']).any?

    errors.add(:base, I18n.t('repos.settings.branch_protection.required_checks_missing'))
  end

  def meets_level_threshold?(user, permission)
    threshold = PERMISSION_LEVEL_THRESHOLDS[permission]
    return false unless threshold

    user.repo_access_level(repo) >= threshold
  end
end
