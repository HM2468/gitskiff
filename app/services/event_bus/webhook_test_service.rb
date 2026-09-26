# frozen_string_literal: true

module EventBus
  class WebhookTestService
    def initialize(hook)
      @hook = hook
    end

    def call
      event_key = @hook.event_keys.first || 'repo.push_code'
      event = NotifyEvent.create!(
        event_key:,
        occurred_at: Time.current,
        team:        @hook.team,
        metadata:    { test: true }
      )
      delivery = NotifyDelivery.create!(
        notify_event:    event,
        channel:         'webhook',
        target:          @hook,
        idempotency_key: "test-#{@hook.id}-#{Time.current.to_i}",
        payload:         Registry.fetch!(event_key)[:serializer].constantize.new(event).call,
        status:          :pending
      )
      Dispatcher::DeliveryJob.perform_later(delivery.id)
    end
  end
end
