# frozen_string_literal: true

module Cicd
  # EventBus listener (EventBus::Listeners): creates the check runs a
  # published event triggers
  class TriggerJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 3

    # Publishers often run inside a transaction; see EventBus::FanoutJob
    self.enqueue_after_transaction_commit = true

    def perform(event_id)
      event = NotifyEvent.find_by(id: event_id)
      Cicd::Trigger.call(event) if event
    end
  end
end
