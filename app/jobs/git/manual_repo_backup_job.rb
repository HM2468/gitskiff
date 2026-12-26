# frozen_string_literal: true

module Git
  # An admin's backup or restore of one repository (RepoBackups::ManualRun),
  # under the lock the request acquired. A backup adds an increment, which
  # keeps the earlier steps of the chain; it takes a full backup, which prunes
  # them, only when there is no sound chain to add to.
  class ManualRepoBackupJob < ApplicationJob
    queue_as :repository_backup
    sidekiq_options retry: 0

    def perform(repo_id, action, lock_token, user_id)
      lock = RepoBackups::Lock.new(repo_id, token: lock_token)
      # The lock expired while the job was queued: another run may hold the repository
      unless lock.renew!
        return RepoBackups::ManualRun.record(repo_id, action, 'failed', error: 'the backup lock expired')
      end

      begin
        repo = Repo.find_by(id: repo_id)
        return unless repo

        RepoBackups::ManualRun.record(repo_id, action, 'running')
        error = action == 'restore' ? restore(repo, lock, user_id) : backup(repo, lock)
        RepoBackups::ManualRun.record(repo_id, action, error ? 'failed' : 'done', error:)
      rescue StandardError => e
        RepoBackups::ManualRun.record(repo_id, action, 'failed', error: e.message)
        Gitskiff::StorageLogger.error({ method: "manual_repo_#{action}", repo_id:, error: e.message })
      ensure
        lock.release
      end
    end

    private

    # nil on success, else the error
    def restore(repo, lock, user_id)
      result = RepoBackups::Restorer.new(repo, lock:, user: User.find_by(id: user_id)).call
      'no backup in the backup storage' if result == :skipped
    end

    def backup(repo, lock)
      record = RepoBackup.find_by(repo_id: repo.id)
      moved = record&.backup_storage.present? && record.backup_storage != repo.storages
      mode = record&.pending_full || moved ? 'full' : 'incremental'
      case RepoBackups::Runner.new(repo, lock:, mode:).call
      when :skipped then 'the repository does not exist on its storage'
      when nil then RepoBackup.find_by(repo_id: repo.id)&.last_error
      end
    end
  end
end
