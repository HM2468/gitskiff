# frozen_string_literal: true

module RepoBackups
  # The restore drill: restores the latest backups of a few repositories into
  # scratch repositories on their storage and compares the checksum with the
  # one recorded before the backup. The repositories least recently verified
  # go first. A failure notifies the super admins
  # (system.repo_backup_verify_failed).
  class Verifier
    SCRATCH_DIR = '@backup-verify'

    def initialize(sample_size: SystemSetting.get(:repo_backup, :verify_sample_size), now: Time.current)
      @sample_size = sample_size
      @now = now
    end

    # Returns { repo_id => true / false } for the repositories drilled
    def call
      candidates.each_with_object({}) do |backup, results|
        Lock.with(backup.repo_id) do |lock|
          ok = verify(backup.reload, lock)
          results[backup.repo_id] = ok unless ok.nil?
        end
      end
    end

    private

    def candidates
      RepoBackup.active.where(last_status: 'ok').where.not(base_backup_id: nil)
                .joins(:repo).includes(:repo)
                .order(Arel.sql('verified_at ASC NULLS FIRST')).limit(@sample_size)
    end

    # true / false, nil when inconclusive (written to since the backup)
    def verify(backup, lock)
      repo = backup.repo
      return nil if backup.changed_since?(backup.latest_at)

      scratch = GitObject::Repository.new(repo.storages, "#{SCRATCH_DIR}/#{repo.id}-#{@now.to_i}")
      client = GitalyClient::RepositoryService.new(scratch)
      begin
        lock.renew!
        restored = client.restore_backup(vanity: repo.repository.raw_repository.gitaly_repository) != :skipped
        ok = restored && client.calculate_checksum == backup.backed_up_checksum
      rescue GRPC::BadStatus, GitObject::Repository::InvalidRepository => e
        error = e.message
        ok = false
      ensure
        remove(client)
      end

      backup.update!(verified_at: @now, verified_ok: ok)
      notify_failure(repo, error) unless ok
      ok
    end

    def remove(client)
      client.remove
    rescue GRPC::BadStatus
      nil
    end

    def notify_failure(repo, error)
      Gitskiff::StorageLogger.error({ method: 'repo_backup_verify', repo_id: repo.id, error: error || 'checksum mismatch' })
      EventBus.publish('system.repo_backup_verify_failed', actor: nil, subject: nil,
                       metadata: { 'repo' => repo.path_with_namespace, 'content' => error.presence })
    end
  end
end
