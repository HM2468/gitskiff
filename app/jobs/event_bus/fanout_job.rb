# frozen_string_literal: true

module EventBus
  class FanoutJob < ApplicationJob
    queue_as :notification
    sidekiq_options retry: 3

    # Publishers often run inside a transaction (after_save / after_destroy,
    # service blocks). Enqueue only once it commits so fanout sees committed
    # data, and drop the job when it rolls back (the NotifyEvent row goes too).
    self.enqueue_after_transaction_commit = true

    def perform(event_id)
      EventBus::Fanout.call(event_id)
    rescue => e
      Gitskiff::AppLogger.error "EventBus::FanoutJob failed for event #{event_id}: #{e.message}"
      raise
    end
  end
end
