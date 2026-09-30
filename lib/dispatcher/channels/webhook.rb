# frozen_string_literal: true

module Dispatcher
  module Channels
    class Webhook
      def initialize(delivery)
        @delivery = delivery
        @event    = delivery.notify_event
        @hook     = delivery.target
      end

      def deliver!
        raise SkipDelivery, 'hook inactive' unless @hook&.active?

        body    = Webhooks::V1::Payload.build(@delivery.payload, delivery_id: @delivery.id).to_json
        context = { timestamp: Time.current.to_i, delivery_id: @delivery.id, event: @event.event_key }
        headers = base_headers(context).merge(@hook.request_headers(body, context))
        HttpDelivery.post!(@delivery, url: @hook.url, body:, headers:, redact: @hook.sensitive_headers)
      end

      private

      def base_headers(context)
        {
          'X-Gitskiff-Event'           => context[:event],
          'X-Gitskiff-Delivery'        => context[:delivery_id].to_s,
          'X-Gitskiff-Timestamp'       => context[:timestamp].to_s,
          'X-Gitskiff-Webhook-Version' => Webhooks::V1::Payload::VERSION
        }
      end
    end
  end
end
