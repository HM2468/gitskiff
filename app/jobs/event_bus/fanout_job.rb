# frozen_string_literal: true

module EventBus
  class FanoutJob < ApplicationJob
    queue_as :notification
    sidekiq_options retry: 3

    def perform(event_id)
      EventBus::Fanout.call(event_id)
    rescue => e
      Gitskiff::AppLogger.error "EventBus::FanoutJob failed for event #{event_id}: #{e.message}"
      raise
    end
  end
end
