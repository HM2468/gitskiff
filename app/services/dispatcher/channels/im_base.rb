# frozen_string_literal: true

module Dispatcher
  module Channels
    # Team IM robots (Feishu / Slack / WeChat Work / DingTalk): post the
    # presentation title to the integration's webhook URL.
    class ImBase
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        route = delivery.target
        raise SkipDelivery, 'route disabled' unless route&.enabled? && route.notify_integration&.enabled?

        HttpDelivery.post!(delivery, url: route.notify_integration.config['webhook_url'], body: build_body(text).to_json)
      end

      private

      attr_reader :delivery

      def text
        payload = delivery.payload
        payload.dig('presentation', 'title').presence ||
          "#{payload.dig('actor', 'name') || 'Someone'} triggered #{payload['event']}"
      end

      def build_body(_text) = raise(NotImplementedError, "#{self.class}#build_body")
    end
  end
end
