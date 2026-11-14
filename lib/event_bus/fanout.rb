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

      deliveries = []

      # User-channel deliveries (database + email)
      user_channels = definition[:available_channels] & Registry::USER_CHANNELS
      if user_channels.any?
        definition[:resolver].constantize.new(event).call.each do |recipient, reason|
          user_channels.each do |channel|
            next unless Preferences::Filter.enabled?(recipient, event, channel)

            deliveries << {
              channel:, recipient:,
              key: idempotency_key(event, channel, 'user', recipient.id),
              **inbox_flags(channel, reason)
            }
          end
        end
      end

      # Webhook channel deliveries
      if definition[:default_channels].include?('webhook') && !event.metadata['suppress_push_hooks']
        RouteResolver.webhook_targets(event).each do |hook|
          key = idempotency_key(event, 'webhook', 'webhook', hook.id)
          deliveries << { channel: 'webhook', target: hook, key: }
        end
      end

      # IM integration deliveries
      (event.metadata['suppress_push_hooks'] ? [] : RouteResolver.integration_targets(event)).each do |route|
        channel = route.notify_integration.provider
        key = idempotency_key(event, channel, 'route', route.id)
        deliveries << { channel:, target: route, key: }
      end

      # Serialized once, and only when something will be delivered
      payload = (event.snapshot.presence || definition[:serializer].constantize.new(event).call) if deliveries.any?

      pending_ids = []
      deliveries.each do |d|
        delivery = NotifyDelivery.find_or_initialize_by(idempotency_key: d.delete(:key))
        unless delivery.persisted?
          delivery.assign_attributes(notify_event: event, payload:, repo_id: event.repo_id, status: :pending, **d)
          delivery.save!
        end
        # Rows left pending by an earlier failed run are dispatched again on retry
        pending_ids << delivery.id if delivery.pending?
      end

      ActiveJob.perform_all_later(pending_ids.map { |id| Dispatcher::DeliveryJob.new(id) })

      event.completed!
    rescue => e
      event&.failed!
      Gitskiff::AppLogger.error "EventBus::Fanout failed for event #{@event_id}: #{e.message}"
      raise
    end

    private

    def inbox_flags(channel, reason)
      return {} unless channel == 'database'

      {
        inbox_mention: reason == 'mentioned',
        inbox_direct:  Recipients::Base::DIRECT_REASONS.include?(reason)
      }
    end

    def idempotency_key(event, channel, target_type, target_id)
      "#{event.id}-#{channel}-#{target_type}-#{target_id}"
    end
  end
end
