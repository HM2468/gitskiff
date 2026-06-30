# frozen_string_literal: true

module EventBus
  class Fanout
    def self.call(event_id)
      new(event_id).call
    end

    def initialize(event_id)
      @event_id = event_id
    end

    def call
      event = NotifyEvent.find(@event_id)
      event.processing!

      definition = Registry.fetch!(event.event_key)

      recipients = resolve_recipients(event, definition)
      webhook_targets = RouteResolver.webhook_targets(event)
      integration_targets = RouteResolver.integration_targets(event)

      deliveries = []

      # User-channel deliveries (database + email)
      recipients.each do |recipient|
        definition[:default_channels].each do |channel|
          next if %w[webhook feishu slack wechat_work dingtalk].include?(channel)

          next unless PreferenceFilter.enabled?(recipient, event, channel)

          payload = serialize(event, definition)
          key = idempotency_key(event, channel, "user", recipient.id)

          deliveries << { channel: channel, recipient: recipient, payload: payload, key: key }
        end
      end

      # Webhook channel deliveries
      if definition[:default_channels].include?("webhook")
        webhook_targets.each do |hook|
          payload = serialize(event, definition)
          key = idempotency_key(event, "webhook", "webhook", hook.id)
          deliveries << { channel: "webhook", target: hook, payload: payload, key: key }
        end
      end

      # IM integration deliveries
      integration_targets.each do |route|
        channel = route.notify_integration.provider
        payload = serialize(event, definition)
        key = idempotency_key(event, channel, "route", route.id)
        deliveries << { channel: channel, target: route, payload: payload, key: key }
      end

      created_ids = []
      deliveries.each do |d|
        delivery = NotifyDelivery.find_or_initialize_by(idempotency_key: d[:key])
        next if delivery.persisted?

        delivery.assign_attributes(
          notify_event: event,
          channel:      d[:channel],
          recipient:    d[:recipient],
          target:       d[:target],
          payload:      d[:payload],
          status:       :pending
        )
        delivery.save!
        created_ids << delivery.id
      end

      event.completed!

      created_ids.each { |id| Dispatcher::DeliveryJob.perform_later(id) }
    rescue => e
      event&.failed!
      Gitskiff::AppLogger.error "EventBus::Fanout failed for event #{@event_id}: #{e.message}"
      raise
    end

    private

    def resolve_recipients(event, definition)
      resolver_class = definition[:resolver].constantize
      resolver_class.new(event).call
    rescue NameError
      []
    end

    def serialize(event, definition)
      serializer_class = definition[:serializer].constantize
      serializer_class.new(event).call
    rescue NameError
      {}
    end

    def idempotency_key(event, channel, target_type, target_id)
      "#{event.id}-#{channel}-#{target_type}-#{target_id}"
    end
  end
end
