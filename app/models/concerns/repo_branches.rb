module RepoBranches
  extend ActiveSupport::Concern

  def get_default_branch
    read_attribute(:default_branch)
  end

  def default_branch
    get_default_branch || discover_default_branch
  end

  def discover_default_branch
    return unless repository.exists?

    branch_name = repository.default_branch
    return branch_name if get_default_branch == branch_name

    update_column(:default_branch, branch_name)
    branch_name
  end

  def get_initial_branch
    @initial_branch ||= namespace.initial_branch
    @initial_branch ||= Gitskiff::Git::DEFAULT_REF_NAME
  end

  def update_default_branch(branch_name = nil)
    branch_name ||= repository.default_branch

    return branch_name if get_default_branch == branch_name

    raise ArgumentError, 'Branch name too long' if branch_name.length > 191

    update_column(:default_branch, branch_name)
    repository.set_default_branch(branch_name)

    after_update_default_branch

    branch_name
  rescue ArgumentError, Gitskiff::Git::Repository::GitError, Gitskiff::Git::Repository::NoRepository => e
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{e}, #{path_with_namespace}"
    nil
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
    repo_info.update_code_of_conduct_path

    update_contributors_count
    update_lang_stats
    repository.copy_gitattributes(get_default_branch)
    repository.expire_branches_cache
    save_readme
    update_files_count
    update_commits_count
  end

  def default_protection_rule
    fetch_protected_branch_by_name(default_branch).try(:current_protection_rule).try(:wildcard)
  end

  def related_pull_request(branch)
    PullRequest.where(
      '(source_repo=:repo_id AND source_branch=:branch) OR (repo_id=:repo_id AND target_branch=:branch)',
      repo_id: self.id,
      branch:
    )
  end

  def fetch_protected_branch_by_name(name)
    ProtectedBranch.find_by(name:, repo_id: id)
  end

  def protected_branch?(branch_name)
    protected_branches.exists?(name: branch_name, branch_type: ProtectedBranch::PB_TYPE_PROTECTED)
  end

  def protected_branch_isreadonly?(branch_name)
    protected_branches.exists?(name: branch_name, branch_type: ProtectedBranch::PB_TYPE_READONLY)
  end

  def get_branch_type(branch_name)
    fetch_protected_branch_by_name(branch_name).try(:branch_type)
  end

  def protected_branch_names
    @protected_branch_names ||= protected_branches.map(&:name)
  end

  def create_or_update_gitskiff_flow_branch(branch, type = 0, ref = 'master')
    return unless branch
    begin
      if repository.branch_names.exclude?(branch)
        repository.add_branch(branch, creator, ref)
        commit = repository.commit(ref)
        Branch.add!(self, creator.id, branch, commit)
      end
      branch = fetch_protected_branch_by_name(branch) || protected_branches.create(name: branch)
      branch.save
      branch.update_attribute(:branch_type, type.to_i)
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
    can?(current_user, :push_code, self) && !branch_name.in?(protected_branches.can_not_write.pluck(:name))
  end

  def update_branches_type
    protected_branches.each do |protected_branch|
      next unless protected_branch.protected?
      next if protected_branch.current_protection_rule.present?
      protected_branch.set_to_normal
    end
  end

  def allow_push?(user, branch_name = nil)
    branch = fetch_protected_branch_by_name(branch_name) if branch_name

    return false if branch&.is_readonly?
    if branch&.protected?
      return false unless branch.really_protected_allow_push?(user)
    end
    can?(user, :push_code, self) && match_branch_rule?(user, branch_name)
  end

  def really_protected_branches_with_cache
    Gitskiff::CacheHelper.cache_model_by_ids(CacheKey.really_protected_branches_list(id), ProtectedBranch) do
      protected_branches.really_protected.ids
    end
  end

  def set_forbid_force_push
    return unless forbid_force_push
    return (self.forbid_force_push = false; update_column(:bits, bits)) unless is_paid_team_repo?
    entries = { 'receive.denyNonFastForwards' => forbid_force_push }
    repository.set_config(entries)
  end

  def match_branch_rule?(current_user, branch_name)
    push_config = self.fetch_push_config
    restrict_branch_enabled = push_config&.restrict_branch
    except_manager = push_config&.except_manager

    return true unless restrict_branch_enabled
    return true if except_manager && can?(current_user, :setting, self)

    branch_rules = self.fetch_branch_rules
    return true unless branch_rules.size > 0

    can_push = false
    branch_rules.each do |rule|
      if rule =~ branch_name
        can_push = true
        break
      end
    end

    can_push
  end
end
