# frozen_string_literal: true

module RepoBackups
  # The repositories the backup window still has to work through today, in
  # priority order. Every query runs on repo_backups' indexes or only on the
  # full-backup day, and a repository attempted today is not offered again.
  class Planner
    def initialize(schedule = Schedule.current, now: Time.current)
      @schedule = schedule
      @now = now
      @day_start = schedule.day_start(now)
    end

    # RepoBackups that need a backup step today: pending full backups, then
    # first backups, then the full-backup day's chains with changes, or the
    # other days' changes since the last backup; a repository moved to another
    # storage is due whatever the day and its changes
    def due
      scope = RepoBackup.active.where.not(changed_at: nil)
                        .where('last_attempt_at IS NULL OR last_attempt_at < ?', @day_start)
                        .joins(:repo).includes(:repo)
      changed = if @schedule.full_backup_day?(@now)
                  scope.where('base_created_at IS NULL OR changed_at > base_created_at')
                else
                  scope.where('latest_at IS NULL OR changed_at > latest_at')
                end
      # Its chain was taken from the old storage: the full backup from the new
      # one replaces it, so a moved repository is offered until it succeeded
      moved = scope.where('repo_backups.backup_storage IS NOT NULL AND repo_backups.backup_storage != repos.storages')
      scope.where(pending_full: true).or(changed).or(moved)
           .order(Arel.sql('pending_full DESC, base_backup_id IS NOT NULL, changed_at'))
    end

    # Repositories for the full-backup day's checksum check: every one not yet
    # backed up or checked today, including those never pushed to
    def unchecked
      return Repo.none unless @schedule.full_backup_day?(@now)

      Repo.where(<<~SQL.squish, day_start: @day_start)
        NOT EXISTS (SELECT 1 FROM repo_backups rb WHERE rb.repo_id = repos.id
                    AND (rb.last_attempt_at >= :day_start OR rb.checked_at >= :day_start))
      SQL
    end
  end
end
