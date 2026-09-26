# frozen_string_literal: true

module Dispatcher
  class DeliveryJob < ApplicationJob
    queue_as :notification
    sidekiq_options retry: 5

    def perform(delivery_id)
      delivery = NotifyDelivery.find_by(id: delivery_id)
      return if delivery.nil? || delivery.delivered? || delivery.skipped?

      delivery.processing!

      Dispatcher.deliver(delivery)

      delivery.update!(status: :delivered, delivered_at: Time.current, attempts_count: delivery.attempts_count + 1)
    rescue Dispatcher::SkipDelivery => e
      delivery.update!(status: :skipped, last_error: e.message.first(2000))
    rescue => e
      delivery&.mark_failed!(e)
      Gitskiff::AppLogger.error "Dispatcher::DeliveryJob failed for delivery #{delivery_id}: #{e.message}"
      raise
    end
  end
end
