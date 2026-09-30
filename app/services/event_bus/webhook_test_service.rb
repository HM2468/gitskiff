# frozen_string_literal: true

module EventBus
  # Sends a sample delivery of one event to a hook. The sample reuses the payload
  # of the latest real event with that key in the hook's repo (or team); without
  # one the object is null. The body is flagged "test": true.
  class WebhookTestService
    def initialize(hook, event_key:)
      @hook      = hook
      @event_key = event_key.presence_in(allowed_keys) || allowed_keys.first
    end

    def call
      event = NotifyEvent.create!(
        event_key:   @event_key,
        occurred_at: Time.current,
        actor:       nil,
        team:        @hook.team,
        repo_id:     @hook.repo_id,
        metadata:    { 'test' => true },
        status:      :completed
      )
      delivery = NotifyDelivery.create!(
        notify_event:    event,
        channel:         'webhook',
        target:          @hook,
        repo_id:         @hook.repo_id,
        idempotency_key: "test-#{@hook.id}-#{event.id}",
        payload:         sample_payload(event),
        status:          :pending
      )
      Dispatcher::DeliveryJob.perform_later(delivery.id)
      delivery
    end

    private

    def allowed_keys
      @allowed_keys ||= @hook.event_keys.presence ||
                        (@hook.custom? ? Registry.subscribable_keys(@hook.level) : Registry.all_webhook_keys)
    end

    def sample_payload(event)
      base = Registry.fetch!(@event_key)[:serializer].constantize.new(event).call.deep_stringify_keys
      real = latest_payload
      return base unless real

      real.merge('event_id' => event.id, 'occurred_at' => base['occurred_at'],
                 'metadata' => real['metadata'].to_h.merge('test' => true))
    end

    def latest_payload
      scope = NotifyDelivery.joins(:notify_event)
                            .where(notify_events: { event_key: @event_key })
                            .where.not(payload: {})
      scope = @hook.repo_id ? scope.where(repo_id: @hook.repo_id) : scope.where(notify_events: { team_id: @hook.team_id })
      payload = scope.where("notify_events.metadata->>'test' IS NULL").order(id: :desc).pick(:payload)
      payload&.except('presentation')
    end
  end
end
