module RepoBranches
  extend ActiveSupport::Concern

  def stored_default_branch
    read_attribute(:default_branch)
  end

  def default_branch
    @default_branch ||= begin
      branch = stored_default_branch
      if branch.blank?
        discover_default_branch
      # The stored value can drift from the actual git ref (e.g. after a
      # branch rename/deletion outside the normal push flow), so verify it
      # still exists before trusting it.
      elsif repository.exists? && repository.branch_exists?(branch)
        branch
      else
        discover_default_branch
      end
    end
  end

  def discover_default_branch
    return unless repository.exists?

    self.class.transaction do
      # Serialize the Git HEAD read with settings changes that lock this row.
      persisted_branch = self.class.where(id: id).lock.pick(:default_branch)
      branch_name = repository.raw_repository.default_branch
      update_column(:default_branch, branch_name) unless persisted_branch == branch_name
      @default_branch = branch_name
    end
  end

  def initial_branch
    @initial_branch ||= namespace.initial_branch
    @initial_branch ||= GitObject::DEFAULT_REF_NAME
  end

  def update_default_branch(branch_name = nil)
    branch_name ||= repository.default_branch

    return branch_name if stored_default_branch == branch_name

    write_default_branch_head!(branch_name)
    update_column(:default_branch, branch_name)

    after_update_default_branch

    branch_name
  rescue ArgumentError, GitObject::Repository::GitError, GitObject::Repository::NoRepository => e
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e}, #{path_with_namespace}"
    nil
  end

  def write_default_branch_head!(branch_name)
    raise ArgumentError, 'Branch name too long' if branch_name.length > 191

    repository.set_default_branch(branch_name)
    @default_branch = branch_name
  end

  def sync_branch_to_db(current_user, branch_name = nil)
    branch_name ||= repository.default_branch
    raw_branch = repository.find_branch(branch_name)
    return if raw_branch.blank?

    begin
      Branch.add_or_recovery_by!(self, current_user.id, raw_branch.name, raw_branch.commit)
    rescue => ex
      nil
    end
  end

  def after_update_default_branch
    update_lang_stats
    repository.expire_branches_cache
    save_readme
  end

  def related_pull_request(branch)
    PullRequest.where(
      'repo_id = :repo_id AND (source_branch = :branch OR target_branch = :branch)',
      repo_id: id,
      branch:
    )
  end

  def fetch_protected_branch_by_name(name)
    branches.without_deleted.find_by(name:)
  end

  def protected_branch?(branch_name)
    effective_branch_protection_state(branch_name) == 'protected'
  end

  def protected_branch_isreadonly?(branch_name)
    effective_branch_protection_state(branch_name) == 'readonly'
  end

  def create_or_update_gitskiff_flow_branch(branch, type = 'none', ref = 'master')
    return unless branch
    state = type.to_s
    return unless Branch.protection_states.key?(state)

    begin
      if repository.branch_names.exclude?(branch)
        repository.add_branch(branch, creator, ref)
        commit = repository.commit(ref)
        Branch.add!(self, creator.id, branch, commit)
      end
      b = branches.without_deleted.find_or_initialize_by(name: branch)
      b.protection_state = state
      b.protection_source = b.protection_state == 'none' ? 'none' : 'manual'
      b.save
    rescue => ex
      Gitskiff::AppLogger.error("add branch: #{branch}, error: #{ex.message}")
    end
  end

  def branch_divergences(source_branch, target_branch = default_branch)
    source_commit_sha = repository.find_branch(source_branch).target
    target_commit_sha = repository.find_branch(target_branch).target

    diverging_commit_counts = repository.diverging_commit_counts(target_commit_sha, source_commit_sha)
    { behind: diverging_commit_counts[0], ahead: diverging_commit_counts[1] }
  end

  def merge_base_commit(source_branch, target_branch = default_branch)
    source_commit_sha = repository.find_branch(source_branch).target
    target_commit_sha = repository.find_branch(target_branch).target
    repository.raw_repository.merge_base(source_commit_sha, target_commit_sha)
  end

  def rebuild_branch_by_merge_base(current_user, branch_name)
    ref = merge_base_commit(branch_name)
    repository.rm_branch(branch_name, current_user)

    if ref.blank? || (commit = repository.commit(ref)).blank?
      return { error: 'Starting point does not exist' }
    end

    rebuild_branch = repository.add_branch(branch_name, current_user, commit.id)
    { rebuild_branch: }
  end

  def can_discard_and_sync?(current_user, branch_name)
    allow_push?(current_user, branch_name)
  end

  def allow_push?(user, branch_name = nil)
    protection_state = branch_name.present? ? effective_branch_protection_state(branch_name) : 'none'

    return false if protection_state == 'readonly'
    if protection_state == 'protected'
      policy = BranchProtectionPolicy.resolve_for(self, branch_name)
      return false unless policy&.user_can_push?(user)
    end
    can?(user, :push_code, self)
  end

  def effective_branch_protection_state(branch_name)
    branch = fetch_protected_branch_by_name(branch_name)
    return branch.protection_state if branch&.protection_source_manual?
    BranchProtectionPolicy.protection_state_for(self, branch_name)
  end

  # The gates derive receive.denyNonFastForwards from the forbid_force_push
  # column on every push, so no repository config is written here; only
  # clear the flag on repos where it cannot apply.
  def set_forbid_force_push
    return unless forbid_force_push
    return if team_scoped?

    self.forbid_force_push = false
    update_column(:bits, bits)
  end
end
