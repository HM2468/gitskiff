# frozen_string_literal: true

module Dispatcher
  module Channels
    class Feishu
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        route = delivery.target
        return unless route&.enabled?

        integration = route.notify_integration
        webhook_url = integration.config['webhook_url']
        return unless webhook_url

        body = build_body
        NotifyLog.record_attempt(delivery) do
          Gitskiff::HttpRequest.execute(
            url:     webhook_url,
            method:  'POST',
            payload: body.to_json,
            headers: { 'Content-Type' => 'application/json' }
          )
        end
      end

      private

      attr_reader :delivery

      def build_body
        payload = delivery.payload
        {
          msg_type: 'text',
          content:  { text: format_text(payload) }
        }
      end

      def format_text(payload)
        actor = payload.dig('actor', 'name') || 'Someone'
        "#{actor} triggered #{payload["event"]}"
      end
    end
  end
end
