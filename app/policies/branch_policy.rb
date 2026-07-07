class BranchPolicy < ApplicationPolicy
  attr_reader :user, :branch

  def initialize(user, branch)
    super
    @user = user
    @branch = branch
    @repo = branch.repo
  end

  def destroy!
    return false unless @user

    return false unless can_push_code_repo

    return false if in_fetch || is_default

    return false if branch_readonly?

    return false if branch_protected? && !branch_protection_policy&.user_can_push?(@user)

    true
  end

  def set_default_branch!
    !in_fetch && !is_default && can_admin_repo
  end

  def team_forbid_zip!
    @repo.team_forbids?('zip')
  end

  def set_attribute!
    can_admin_repo
  end

  def update!
    return true if can_admin_repo

    return false if branch_protected? || branch_readonly?

    can_push_code_repo
  end

  def multiple_destroy!
    !in_fetch && !is_default && can_admin_repo && !branch_readonly?
  end

  def download_code!
    Pundit.policy(@user, @repo).download_code!
  end

  def recoverable!
    @repo.repository&.commit(@branch.commit_sha)
  end

  def in_fetch
    @in_fetch ||= (!@repo.import_url.blank? || @repo.fork?) && @repo.in_fetch || wait_fork
  end

  def wait_fork
    @wait_fork ||= !@repo.repository.has_visible_content? && @repo.in_fetch
  end

  def is_default
    @is_default ||= @branch.name == @repo.repository&.default_branch
  end

  def can_admin_repo
    @can_admin_repo ||= Pundit.policy(@user, @repo).setting!
  end

  def can_push_code_repo
    @can_push_code_repo ||= Pundit.policy(@user, @repo).push_code!
  end

  def branch_protection_state
    @branch_protection_state ||= @repo.effective_branch_protection_state(@branch.name)
  end

  def branch_protected?
    branch_protection_state == 'protected'
  end

  def branch_readonly?
    branch_protection_state == 'readonly'
  end

  def branch_protection_policy
    @branch_protection_policy ||= BranchProtectionPolicy.resolve_for(@repo, @branch.name)
  end
end
