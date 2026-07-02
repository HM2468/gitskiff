# frozen_string_literal: true

module Dispatcher
  module Channels
    class WechatWork
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        route = delivery.target
        return unless route&.enabled?

        integration = route.notify_integration
        webhook_url = integration.config['webhook_url']
        return unless webhook_url

        Http::RequestJob.perform_later(
          url:           webhook_url,
          method:        'POST',
          payload:       build_body.to_json,
          headers:       { 'Content-Type' => 'application/json' },
          response_opts: { notify_delivery_id: delivery.id }
        )
      end

      private

      attr_reader :delivery

      def build_body
        payload = delivery.payload
        actor = payload.dig('actor', 'name') || 'Someone'
        {
          msgtype: 'text',
          text:    { content: "#{actor} triggered #{payload["event"]}" }
        }
      end
    end
  end
end
