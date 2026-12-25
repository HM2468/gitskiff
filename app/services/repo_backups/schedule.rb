# frozen_string_literal: true

module RepoBackups
  # When repository backups run and which step one repository needs, from
  # the repo_backup system settings. It touches neither the database nor
  # Gitaly.
  #
  # Backups run in a daily window of the server's local time (time_zone; the
  # server itself runs in UTC). The full-backup day (Sunday by default) only
  # takes full backups, the other days only increments, and a repository is
  # only backed up when a push changed it (RepoBackup#changed_at):
  #
  #   no chain yet                                full
  #   pending_full (Sunday's did not complete,
  #   or an increment failed)                     full
  #   moved to another storage                    full
  #   full-backup day, changed since the chain    full
  #   chain older than max_chain_days, changed    full (a missed full-backup day)
  #   another day, changed since the last backup  incremental
  #   otherwise                                   nothing
  class Schedule
    Config = Data.define(:time_zone, :window_start_hour, :window_end_hour, :full_backup_wday, :max_chain_days)

    def self.current
      new(Config.new(**Config.members.index_with { |field| SystemSetting.get(:repo_backup, field) }))
    end

    attr_reader :config

    def initialize(config)
      @config = config
      @zone = ActiveSupport::TimeZone[config.time_zone.to_s]
    end

    # An unknown time zone keeps the window shut rather than guessing when
    # the server is idle
    def valid_time_zone? = !@zone.nil?

    def local(time) = time.in_time_zone(@zone)

    # Whether a backup may start at time. A window whose end hour is not after
    # its start hour wraps past midnight; equal hours mean no window.
    def window_open?(time = Time.current)
      return false unless valid_time_zone?

      start_hour, end_hour = config.window_start_hour, config.window_end_hour
      hour = local(time).hour
      if start_hour < end_hour
        hour >= start_hour && hour < end_hour
      else
        start_hour != end_hour && (hour >= start_hour || hour < end_hour)
      end
    end

    # The start of the local day time falls on: a repository gets at most one
    # backup step per local day
    def day_start(time) = local(time).beginning_of_day

    def full_backup_day?(time) = local(time).wday == config.full_backup_wday

    # :full, :incremental or nil (nothing to do today) for backup, the
    # repository's RepoBackup, when the repository is on storage
    def step_for(backup, storage:, at: Time.current)
      return :full if backup.base_backup_id.nil? || backup.pending_full
      return :full if storage.present? && backup.backup_storage.present? && backup.backup_storage != storage
      return (backup.changed_since?(backup.base_created_at) ? :full : nil) if full_backup_day?(at)
      return :full if chain_expired?(backup, at) && backup.changed_since?(backup.base_created_at)

      backup.changed_since?(backup.latest_at) ? :incremental : nil
    end

    private

    def chain_expired?(backup, at)
      backup.base_created_at.nil? || backup.base_created_at < at - config.max_chain_days.days
    end
  end
end
