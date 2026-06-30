# frozen_string_literal: true

module Dispatcher
  class DeliveryJob < ApplicationJob
    queue_as :notification
    sidekiq_options retry: 5

    def perform(delivery_id)
      delivery = NotifyDelivery.find(delivery_id)

      return if delivery.delivered?
      return if delivery.skipped?

      delivery.processing!

      Dispatcher::Router.deliver!(delivery)

      delivery.update!(
        status:       :delivered,
        delivered_at: Time.current
      )
    rescue => e
      delivery&.mark_failed!(e)
      Gitskiff::AppLogger.error "Dispatcher::DeliveryJob failed for delivery #{delivery_id}: #{e.message}"
      raise
    end
  end
end
