# frozen_string_literal: true

module Git
  # The weekly restore drill (RepoBackups::Verifier), queued once on the day
  # after the full-backup day by Git::BackupRepositoriesJob
  class VerifyRepoBackupsJob < ApplicationJob
    queue_as :repository_backup
    sidekiq_options retry: 0

    def perform(sample_size = nil)
      RepoBackups::Verifier.new(**{ sample_size: }.compact).call
    end
  end
end
