# frozen_string_literal: true

module Git
  # Daily retention sweep of <storage>/trash, where deleted repositories are
  # parked by GitObject::Repository#remove. Gitaly's CleanupTrash RPC does the
  # removal (threshold in SystemSetting :retention, default from settings.yml
  # gitskiff.git); this job only fans out to every configured storage.
  class TrashCleanupJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 0

    def perform
      retention_seconds = SystemSetting.get(:retention, :git_trash_days).days.to_i

      # Setting.get_new_namespace_route is the storage inventory in every
      # environment. Settings.repositories exists only in the test section of
      # settings.yml — reading it here crashed dev/prod with
      # "undefined method 'storages' for nil".
      Setting.get_new_namespace_route.each do |storage|
        request = Gitaly::CleanupTrashRequest.new(storage_name: storage, retention_seconds:)

        response = Gitaly::Client.call(storage, :repository_service, :cleanup_trash, request,
                                     timeout: Gitaly::Client.long_timeout)

        removed = response.each.map(&:relative_path)
        Gitskiff::StorageLogger.info({ storage:, method: 'cleanup_trash', removed_count: removed.size, removed: })
      end

      purge_backups(retention_seconds)
    end

    private

    # Deletes the backups of repositories deleted longer than the trash
    # retention ago, when their trash went too. A storage without backups
    # configured keeps the row, to try again once they are.
    def purge_backups(retention_seconds)
      RepoBackup.where(repo_deleted_at: ...retention_seconds.seconds.ago).find_each do |backup|
        # Never backed up (deleted before its first backup, or while backups
        # were off): there is nothing in the storage, and no storage to ask
        if backup.backup_storage.nil?
          backup.destroy!
          next
        end

        RepoBackups::Lock.with(backup.repo_id) do |lock|
          lock.renew!
          Gitaly::Client::RepositoryService.new(backup.git_repository).delete_all_backups
          backup.destroy!
        end
      rescue GRPC::BadStatus => e
        Gitskiff::StorageLogger.error({ method: 'purge_repo_backups', repo_id: backup.repo_id, error: e.message })
      end
    end
  end
end
