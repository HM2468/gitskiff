# frozen_string_literal: true

module Dispatcher
  module Channels
    class Webhook
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        hook = delivery.target
        return unless hook

        Webhook::HttpRequestJob.perform_later(
          hook.id,
          delivery.payload,
          notify_delivery_id: delivery.id
        )
      end

      private

      attr_reader :delivery
    end
  end
end
