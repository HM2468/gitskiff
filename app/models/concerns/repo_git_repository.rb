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

    self.save

    releases.destroy_all
    pull_requests.destroy_all
    branches.without_deleted.update_all(protection_state: 'none', protection_source: 'none')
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
    namespace.address
  end
end
