module RepoGitRepository
  extend ActiveSupport::Concern

  def repository_prefix
    StoragesAndDiskPath::REPOSITORY_PATH_PREFIX
  end

  def repository
    @repository ||= ::Repository.new(self)
  end

  def reload_repository
    @repository = nil
  end

  def git_objects_poolable?
    storages == '192.168.3.50' &&
      hashed_disk_path? && !fork? && visibility_public? && repository.exists?
  end

  def create_new_pool_repository
    return unless git_objects_poolable?
    return pool_repository if pool_repository

    pool = PoolRepository.find_or_create_by!(storages:, source_repo: self)
    update_column(:pool_repository_id, pool.id)

    pool.schedule unless pool.scheduled?
    pool
  end

  def join_pool_repository
    return unless pool_repository

    ObjectPool::JoinWorker.perform_async(pool_repository.id, self.id)
  end

  def link_pool_repository
    pool_repository&.link_repository(repository)
  end

  def leave_pool_repository
    pool_repository&.mark_obsolete_if_last(repository)
  end

  def close_repo
    @repository && @repository.close
  end

  def valid_repo?
    repository.has_visible_content?
  rescue
    errors.add(:path, 'Git repository path is invalid or inaccessible')
    false
  end

  def empty_repo?
    repository.empty?
  end

  def repo_exist?
    repository.exists?
  end

  def commit
    repository.head_commit
  end

  def tree
    repository.head_tree
  end

  def has_push?
    events.code_push.exists?
  end

  def readme
    @readme ||= tree.readme
  end

  def has_readme?
    tree && tree.has_readme?
  end

  def clear_repo
    repository.remove
    repository.create_repository

    clean_readonly_items

    self.block = 'unblock'
    self.save

    releases.destroy_all
    pull_requests.destroy_all
    protected_branches.delete_all
    branches.destroy_all
    async_update_size

    on_repo_after_clear

    true
  end

  def expire_repo_cache
    reload_repository
    return if repository.empty?
    repository.expire_cache
    repository.expire_tags_cache
    repository.expire_branches_cache
    repository.expire_exists_cache
  end

  def storage_name_primary?(storage_name: nil)
    return false if storage_name.blank?
    return true if storage_name == storages

    metadata = repository.metadata rescue nil
    return false if metadata.blank?
    return false if metadata.primary.blank?

    metadata.primary == storage_name
  end

  def ha_enabled?
    storages.end_with?('praefect-pub-gitskiff')
  end

  def legacy_storages
    if team_id == Team::OPENHARMONY_ID
      team&.address || namespace.address
    else
      namespace.address
    end
  end
end
