# frozen_string_literal: true

module RepoBackups
  # One backup step of one repository, under its lock (Git::BackupRepositoryJob):
  #
  #   auto         the step RepoBackups::Schedule asks for today, if any
  #   full         a full backup now, whatever the schedule says
  #   incremental  an increment now (a full backup when there is no chain)
  #   check        the full-backup day's safety net for repositories without
  #                a recorded change: compare CalculateChecksum with the one
  #                of the last backup and take a full backup on a mismatch,
  #                a write that no push event reported
  #
  # A full backup that succeeds becomes the chain: every other backup of the
  # repository is pruned. A failed increment, or a failed full backup, sets
  # pending_full, so the next window takes a full backup.
  class Runner
    MODES = %w[auto full incremental check].freeze
    ZERO_CHECKSUM = '0' * 40

    def initialize(repo, lock:, mode: 'auto', schedule: Schedule.current, client: nil, now: Time.current)
      raise ArgumentError, "unknown backup mode #{mode}" unless MODES.include?(mode)

      @repo = repo
      @lock = lock
      @mode = mode
      @schedule = schedule
      @client = client || Gitaly::Client::RepositoryService.new(repo.repository.raw_repository)
      @now = now
    end

    # The step taken (:full / :incremental), :skipped, or nil
    def call
      backup = RepoBackup.find_or_initialize_by(repo_id: @repo.id) { |b| b.disk_path = @repo.disk_path }
      return check(backup) if @mode == 'check'

      step = case @mode
             when 'full' then :full
             when 'incremental' then backup.base_backup_id ? :incremental : :full
             else @schedule.step_for(backup, storage: @repo.storages, at: @now)
             end
      run(backup, step) if step
    end

    private

    def check(backup)
      checksum = gitaly { @client.calculate_checksum }
      # Unchanged since the last backup, or empty and never pushed to
      unchanged = checksum == backup.backed_up_checksum ||
                  (backup.base_backup_id.nil? && (checksum.nil? || checksum == ZERO_CHECKSUM))
      if unchanged
        backup.update!(checked_at: @now)
        return nil
      end

      Gitskiff::StorageLogger.info({ method: 'repo_backup_check', repo_id: @repo.id,
                                     message: 'repository changed without a push event; taking a full backup' })
      backup.assign_attributes(changed_at: @now, checked_at: @now)
      run(backup, :full)
    rescue GRPC::BadStatus, GitObject::Repository::InvalidRepository => e
      # The check could not run, which says nothing about the chain: counted as
      # today's check (the window stops offering the repository), the last
      # backup status stays
      backup.update!(checked_at: @now, last_error: e.message.to_s.truncate(2000))
      Gitskiff::StorageLogger.error({ method: 'repo_backup_check', repo_id: @repo.id, error: e.message })
      nil
    end

    def run(backup, step)
      started_at = @now
      checksum = gitaly { @client.calculate_checksum }
      backup_id = started_at.utc.strftime('%Y%m%dT%H%M%SZ')
      result = gitaly { @client.backup(backup_id:, incremental: step == :incremental) }

      if result == :skipped
        backup.update!(last_status: 'skipped', last_error: nil, last_attempt_at: @now)
        return :skipped
      end

      attributes = { latest_backup_id: backup_id, latest_at: started_at, backed_up_checksum: checksum,
                     backup_storage: @repo.storages, disk_path: @repo.disk_path, pending_full: false,
                     last_status: 'ok', last_error: nil, last_attempt_at: @now }
      attributes.merge!(step == :full ? { base_backup_id: backup_id, base_created_at: started_at, steps: 1 }
                                      : { steps: backup.steps + 1 })
      backup.update!(attributes)
      prune(backup) if step == :full || backup.last_pruned_at.nil? || backup.last_pruned_at < backup.base_created_at
      step
    rescue GRPC::BadStatus, GitObject::Repository::InvalidRepository => e
      fail!(backup, step, e)
    end

    # A failed prune keeps the backups it should have deleted; the next
    # successful step tries again
    def prune(backup)
      gitaly { @client.prune_backups(keep_backup_id: backup.base_backup_id) }
      backup.update!(last_pruned_at: @now)
    rescue GRPC::BadStatus => e
      Gitskiff::StorageLogger.info({ method: 'repo_backup_prune', repo_id: @repo.id, error: e.message })
    end

    def fail!(backup, step, error)
      backup.update!(last_status: 'failed', last_error: error.message.to_s.truncate(2000), last_attempt_at: @now,
                     pending_full: true)
      Gitskiff::StorageLogger.error({ method: 'repo_backup', repo_id: @repo.id, step:, error: error.message })
      nil
    end

    def gitaly
      @lock.renew!
      yield
    end
  end
end
