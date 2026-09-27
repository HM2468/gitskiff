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

        body = @delivery.payload.except('presentation').to_json
        HttpDelivery.post!(@delivery, url: @hook.url, body:, headers: base_headers.merge(@hook.sign_header(body)),
                                      redact: [ @hook.auth_header ].compact)
      end

      private

      def base_headers
        {
          'X-Gitskiff-Event'     => @event.event_key,
          'X-Gitskiff-Delivery'  => @delivery.id.to_s,
          'X-Gitskiff-Timestamp' => Time.current.to_i.to_s
        }
      end
    end
  end
end
