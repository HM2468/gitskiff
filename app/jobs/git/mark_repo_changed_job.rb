# frozen_string_literal: true

module Git
  # Records a write to a repository for the backup schedule (RepoBackup
  # #changed_at). Listens to repo.push_code and repo.push_tag
  # (EventBus::Listeners): every branch and tag write, web edits and merges
  # included, ends in one of them.
  class MarkRepoChangedJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 3

    # Publishers often run inside a transaction; see EventBus::FanoutJob
    self.enqueue_after_transaction_commit = true

    def perform(event_id)
      event = NotifyEvent.find_by(id: event_id)
      repo = event && Repo.find_by(id: event.repo_id)
      RepoBackup.mark_changed(repo, at: event.occurred_at) if repo
    end
  end
end
