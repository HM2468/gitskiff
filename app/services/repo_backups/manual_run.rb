# frozen_string_literal: true

module RepoBackups
  # A backup or restore an admin starts from the admin panel
  # (Git::ManualRepoBackupJob), whatever the backup window and switch say. The
  # request acquires the repository's backup lock and hands it to the job, so
  # a second run is refused from the moment the first one is queued. The
  # outcome of the last run is kept in cratos Redis for the panel.
  module ManualRun
    ACTIONS = %w[backup restore].freeze
    STATUS_TTL = 7.days.to_i

    Status = Data.define(:action, :state, :error, :at)

    module_function

    # false when a backup, restore or other run holds or awaits the repository
    def start(repo, action, user:)
      raise ArgumentError, "unknown action #{action}" unless ACTIONS.include?(action)

      lock = Lock.new(repo.id)
      return false unless lock.acquire

      begin
        # A scheduled job that is still queued holds a slot, not yet the lock
        if Slots.held?(repo.storages, repo.id)
          lock.release
          return false
        end

        record(repo.id, action, 'queued')
        Git::ManualRepoBackupJob.perform_later(repo.id, action, lock.token, user.id)
      rescue StandardError
        lock.release
        raise
      end
      true
    end

    def busy?(repo) = Lock.held?(repo.id) || Slots.held?(repo.storages, repo.id)

    def record(repo_id, action, state, error: nil)
      redis.set(key(repo_id), { action:, state:, error: error&.truncate(500), at: Time.current.iso8601 }.to_json,
                ex: STATUS_TTL)
    end

    def status(repo_id)
      json = redis.get(key(repo_id))
      return unless json

      data = JSON.parse(json, symbolize_names: true)
      Status.new(**data, at: Time.zone.iso8601(data[:at]))
    end

    def key(repo_id) = "repo-backup:manual:#{repo_id}"

    def redis = Gitskiff::Application.config.redis_cratos
  end
end
