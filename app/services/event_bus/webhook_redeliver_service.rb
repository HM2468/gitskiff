# frozen_string_literal: true

module EventBus
  # Queues a copy of an earlier webhook delivery: same event and stored payload,
  # new delivery row (so delivery_id and the attempt history are fresh).
  class WebhookRedeliverService
    def initialize(delivery)
      @delivery = delivery
    end

    def call
      copy = NotifyDelivery.create!(
        notify_event_id: @delivery.notify_event_id,
        channel:         @delivery.channel,
        target:          @delivery.target,
        repo_id:         @delivery.repo_id,
        payload:         @delivery.payload,
        idempotency_key: "redeliver-#{@delivery.id}-#{SecureRandom.hex(6)}",
        status:          :pending
      )
      Dispatcher::DeliveryJob.perform_later(copy.id)
      copy
    end
  end
end
