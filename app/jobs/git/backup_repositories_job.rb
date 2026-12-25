# frozen_string_literal: true

module Git
  # The backup window's scheduler, run every ten minutes by sidekiq-cron.
  # Outside the window (repo_backup system settings), or with backups
  # switched off, it does nothing. Inside it fills every storage's free slots
  # (concurrency_per_storage) with Git::BackupRepositoryJob: the repositories
  # RepoBackups::Planner#due offers first, then, on the full-backup day, the
  # checksum check of the others. On the day after the full-backup day it
  # queues the restore drill once. Each tick picks up where the last one
  # stopped, so a window that is too short continues the next night.
  class BackupRepositoriesJob < ApplicationJob
    queue_as :repository_backup
    sidekiq_options retry: 0

    BATCH = 500

    def perform
      return unless SystemSetting.enabled?(:repo_backup)

      now = Time.current
      schedule = RepoBackups::Schedule.current
      return unless schedule.window_open?(now)

      capacity = SystemSetting.get(:repo_backup, :concurrency_per_storage)
      planner = RepoBackups::Planner.new(schedule, now:)

      planner.due.limit(BATCH).each { |backup| enqueue(backup.repo, 'auto', capacity) }
      planner.unchecked.limit(BATCH).each { |repo| enqueue(repo, 'check', capacity) }
      verify_once(schedule, now)
    end

    private

    def enqueue(repo, mode, capacity)
      storage = repo.storages
      return unless RepoBackups::Slots.take(storage, repo.id, capacity)

      Git::BackupRepositoryJob.perform_later(repo.id, mode, storage, true)
    end

    def verify_once(schedule, now)
      return unless schedule.local(now).wday == (schedule.config.full_backup_wday + 1) % 7

      key = "repo-backup:verified:#{schedule.day_start(now).to_date}"
      redis = Gitskiff::Application.config.redis_cratos
      Git::VerifyRepoBackupsJob.perform_later if redis.set(key, '1', ex: 2.days.to_i, nx: true)
    end
  end
end
