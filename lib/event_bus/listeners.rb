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
      'repo.push_code'         => %w[Cicd::TriggerJob]
    }.freeze

    module_function

    def jobs_for(event_key) = JOBS.fetch(event_key, []).map(&:constantize)

    def enqueue(event)
      jobs_for(event.event_key).each { |job| job.perform_later(event.id) }
    end
  end
end
