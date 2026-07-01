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
        Dispatcher::Webhooks::PayloadBuilder.call(
          event_key: @event.event_key,
          subject:   @event.subject,
          actor:     @event.actor,
          team:      @event.team,
          metadata:  @event.metadata
        ).to_json
      rescue => e
        Gitskiff::AppLogger.error "Dispatcher::Channels::Webhook#build_payload failed for #{@event.event_key}: #{e.message}"
        nil
      end

      def send_request(payload_body)
        url = @hook.url
        return if blocked?(url)

        headers = base_headers.merge(@hook.sign_header(payload_body))

        Http::RequestJob.perform_later(
          url:     url,
          method:  "POST",
          payload: payload_body,
          headers: headers,
          response_opts: { notify_delivery_id: @delivery.id }
        )
      end

      def base_headers
        {
          "Content-Type"         => "application/json",
          "X-Gitskiff-Event"     => @event.event_key,
          "X-Gitskiff-Delivery"  => @delivery.id.to_s,
          "X-Gitskiff-Timestamp" => Time.current.to_i.to_s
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
