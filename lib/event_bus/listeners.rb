# frozen_string_literal: true

module EventBus
  # Domain consumers of published events besides Fanout: each listed job gets
  # the NotifyEvent id once the publishing transaction commits. Listeners do
  # not reach inboxes, mail, webhooks or IM; the notification pipeline is
  # unchanged. Every key must be declared in the Registry.
  module Listeners
    JOBS = {
      'pull_request.created'   => %w[Cicd::TriggerJob],
      'pull_request.reopened'  => %w[Cicd::TriggerJob],
      'pull_request.push_code' => %w[Cicd::TriggerJob],
      # Git::MarkRepoChangedJob: the repository backup schedule (RepoBackup)
      'repo.push_code'         => %w[Cicd::TriggerJob Git::MarkRepoChangedJob],
      'repo.push_tag'          => %w[Git::MarkRepoChangedJob]
    }.freeze

    module_function

    # skip_ci (a push receipt's event: its CI comes from Cicd::PushTriggerJob,
    # one run per push instead of one per ref's event) drops the CI listener
    # only; the other listeners do not run CI and still get the event
    def jobs_for(event_key, skip_ci: false)
      jobs = JOBS.fetch(event_key, [])
      jobs -= %w[Cicd::TriggerJob] if skip_ci
      jobs.map(&:constantize)
    end

    def enqueue(event)
      jobs_for(event.event_key, skip_ci: event.metadata['skip_ci']).each { |job| job.perform_later(event.id) }
    end
  end
end
