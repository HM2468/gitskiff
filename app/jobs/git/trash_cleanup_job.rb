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

        response = GitalyClient.call(storage, :repository_service, :cleanup_trash, request,
                                     timeout: GitalyClient.long_timeout)

        removed = response.each.map(&:relative_path)
        Gitskiff::StorageLogger.info({ storage:, method: 'cleanup_trash', removed_count: removed.size, removed: })
      end
    end
  end
end
