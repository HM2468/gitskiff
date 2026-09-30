# frozen_string_literal: true

module Dispatcher
  class DeliveryJob < ApplicationJob
    RETRIES = 5
    # First attempt plus Sidekiq retries; mark_failed! counts each failed one
    MAX_ATTEMPTS = RETRIES + 1

    queue_as :notification
    sidekiq_options retry: RETRIES

    def perform(delivery_id)
      delivery = NotifyDelivery.find_by(id: delivery_id)
      return if delivery.nil? || delivery.delivered? || delivery.skipped?

      delivery.processing!

      Dispatcher.deliver(delivery)

      delivery.update!(status: :delivered, delivered_at: Time.current, attempts_count: delivery.attempts_count + 1)
      web_hook(delivery)&.delivery_succeeded!
    rescue Dispatcher::SkipDelivery => e
      delivery.update!(status: :skipped, last_error: e.message.first(2000))
    rescue => e
      delivery&.mark_failed!(e)
      web_hook(delivery)&.delivery_failed! if delivery && delivery.attempts_count >= MAX_ATTEMPTS
      Gitskiff::AppLogger.error "Dispatcher::DeliveryJob failed for delivery #{delivery_id}: #{e.message}"
      raise
    end

    private

    def web_hook(delivery)
      delivery.target if delivery.target_type == 'WebHook'
    end
  end
end
