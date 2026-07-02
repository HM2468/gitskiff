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
        return unless @hook&.active?

        payload_body = build_payload_body
        return unless payload_body.present?

        send_request(payload_body)
      end

      private

      def build_payload_body
        @delivery.payload.to_json
      end

      def send_request(payload_body)
        url = @hook.url
        return if blocked?(url)

        headers = base_headers.merge(@hook.sign_header(payload_body))

        Http::RequestJob.perform_later(
          url:,
          method:  'POST',
          payload: payload_body,
          headers:,
          response_opts: { notify_delivery_id: @delivery.id }
        )
      end

      def base_headers
        {
          'Content-Type'         => 'application/json',
          'X-Gitskiff-Event'     => @event.event_key,
          'X-Gitskiff-Delivery'  => @delivery.id.to_s,
          'X-Gitskiff-Timestamp' => Time.current.to_i.to_s
        }
      end

      def blocked?(url)
        Gitskiff::UrlBlocker.blocked_url?(
          url,
          schemes:             %w[http https],
          allow_localhost:     false,
          allow_local_network: false
        )
      end
    end
  end
end
