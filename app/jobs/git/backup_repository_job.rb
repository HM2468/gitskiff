# frozen_string_literal: true

module Git
  # One backup step of one repository (RepoBackups::Runner) under its lock.
  # A scheduled job (Git::BackupRepositoriesJob) holds a slot of its storage,
  # which it frees when it ends, and does not start once the window has
  # closed; a manual one (bin/rails gitaly:backup) ignores the window.
  class BackupRepositoryJob < ApplicationJob
    queue_as :repository_backup
    sidekiq_options retry: 0

    def perform(repo_id, mode = 'auto', storage = nil, scheduled = false)
      schedule = RepoBackups::Schedule.current
      repo = Repo.find_by(id: repo_id)
      return unless repo
      return if scheduled && !schedule.window_open?

      RepoBackups::Lock.with(repo_id) do |lock|
        RepoBackups::Runner.new(repo, lock:, mode:, schedule:).call
      end
    ensure
      RepoBackups::Slots.release(storage, repo_id) if storage
    end
  end
end
