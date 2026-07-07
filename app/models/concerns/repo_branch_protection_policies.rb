module RepoBranchProtectionPolicies
  extend ActiveSupport::Concern

  def effective_policy_for(branch_name = nil)
    return default_branch_protection_policy if branch_name.blank?
    BranchProtectionPolicy.resolve_for(self, branch_name)
  end

  # The default policy: the first active policy with a `default` target.
  def default_branch_protection_policy
    @default_branch_protection_policy ||= begin
      branch_protection_policies.active_policies
                                 .includes(:targets)
                                 .find { |p| p.targets.any?(&:target_default?) } ||
        init_default_branch_protection_policy
    end
  end

  def create_default_branch_protection_policy
    return if branch_protection_policies.active_policies
                .joins(:targets).where(branch_protection_targets: { target_type: 'default' }).exists?

    ActiveRecord::Base.transaction do
      policy = branch_protection_policies.create!(
        name:                    "Default",
        state:                   "active",
        push_permission:         "no_one",
        merge_permission:        "team_maintainers",
        require_pull_request:    false,
        approval_strategy:       "count",
        required_approval_count: 1,
        mode:                    "standard",
        created_by_id:           creator_id
      )

      policy.targets.create!(
        repo_id:            id,
        target_type:        "default",
        pattern:            "*",
        normalized_pattern: "*"
      )

      if creator_id.present?
        policy.members.create!(
          repo_id:         id,
          user_id:         creator_id,
          permission_type: "reviewer",
          approval_weight: 1
        )
      end

      policy
    end
  rescue ActiveRecord::RecordNotUnique
    nil
  end

  # Returns reviewer/maintainer members for the policy matching a branch.
  def default_policy_members(branch_name = nil)
    policy = effective_policy_for(branch_name)
    return BranchProtectionPolicyMember.none if policy.blank?
    policy.members.where(permission_type: %w[reviewer maintainer])
  end

  # Returns users who are reviewers for the given branch's policy.
  def default_reviewers(branch_name = nil)
    User.where(id: default_policy_members(branch_name).pluck(:user_id))
  end

  def default_reviewers_with_cache
    Gitskiff::CacheHelper.cache_model_by_ids(CacheKey.repo_default_reviewers(id), User) do
      default_reviewers.ids
    end
  end

  # Update reviewer members for the default policy and sync min_pr_reviewers.
  def update_reviewer(assigners, assign_num)
    policy = default_branch_protection_policy
    return unless policy

    ActiveRecord::Base.transaction do
      policy.members.where(permission_type: %w[reviewer maintainer]).destroy_all

      Array(assigners).each do |a|
        policy.members.create!(
          repo_id:         id,
          user_id:         a[:user_id],
          permission_type: a[:role] == 'maintainer' ? 'maintainer' : 'reviewer',
          approval_weight: a[:role] == 'maintainer' ? 3 : 1
        )
      end

      policy.update!(required_approval_count: assign_num)
      self.update!(min_pr_reviewers: assign_num)
    end

    Rails.cache.delete(CacheKey.repo_default_reviewers(id))
  rescue StandardError => e
    Gitskiff::AppLogger.error "Update reviewer error[#{id}]: #{e.message}"
  end

  private

  def init_default_branch_protection_policy
    create_default_branch_protection_policy
    branch_protection_policies.active_policies
                               .includes(:targets)
                               .find { |p| p.targets.any?(&:target_default?) }
  end
end
