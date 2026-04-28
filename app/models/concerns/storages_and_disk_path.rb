# frozen_string_literal: true

module StoragesAndDiskPath
  extend ActiveSupport::Concern

  REPOSITORY_PATH_PREFIX = 'repos'
  WIKIS_REPOSITORY_PATH_PREFIX = 'wikis'
  CODES_REPOSITORY_PATH_PREFIX = 'codes'
  TRASH_REPOSITORY_PATH_PREFIX = 'trash'
  POOL_PATH_PREFIX = 'pools'

  included do
    if respond_to?(:after_create)
      after_create do
        update_columns(storages: compute_storages, disk_path: hashed_disk_path)
      end
    end

    if respond_to?(:after_commit)
      after_commit :record_storage_change
    end
  end

  def gl_repository
    "#{self.class.name.underscore}-#{self.id}"
  end

  def compute_storages
    storages.presence || legacy_storages
  end

  def legacy_disk_path
    magic_path(path_with_namespace)
  end

  def hashed_disk_path?
    disk_path&.start_with?(
      REPOSITORY_PATH_PREFIX,
      WIKIS_REPOSITORY_PATH_PREFIX,
      CODES_REPOSITORY_PATH_PREFIX,
      TRASH_REPOSITORY_PATH_PREFIX,
      POOL_PATH_PREFIX)
  end

  # Disk path is used to build repository path on disk
  #
  # @return [String] combination of base_dir and the repository own name
  # without `.git`, `.wiki.git`, or any other extension
  def hashed_disk_path
    "#{repository_prefix}/#{disk_hash[0..1]}/#{disk_hash[2..3]}/#{disk_hash}" if disk_hash
  end

  private

  # Generates the hash for the repository path and name on disk
  # If you need to refer to the repository on disk, use the `#disk_path`
  def disk_hash
    @disk_hash ||= Digest::SHA2.hexdigest(self.id.to_s) if self.id
  end

  def record_storage_change
    info = {}

    if previous_changes.has_key?('storages')
      info[:storages_change] = previous_changes['storages']
    end

    if previous_changes.has_key?('disk_path')
      info[:disk_path_change] = previous_changes['disk_path']
    end

    return unless info.present?

    unless self.is_a?(PoolRepository)
      info[:gl_repository] = gl_repository
      info[:gl_repo_path] = self.path_with_namespace
    end

    Gitskiff::StorageLogger.info(info)
  end
end
