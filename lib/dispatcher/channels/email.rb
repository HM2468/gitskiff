# frozen_string_literal: true

module Dispatcher
  module Channels
    class Email
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        raise SkipDelivery, 'recipient has no email' if delivery.recipient.try(:email).blank?

        presentation = delivery.payload['presentation']
        raise ArgumentError, "No presentation for event: #{delivery.notify_event.event_key}" unless presentation

        Dispatcher::Mailer
          .with(
            recipient:    delivery.recipient,
            presentation:,
            event_key:    delivery.notify_event.event_key
          )
          .event_notification
          .deliver_now
      end

      private

      attr_reader :delivery
    end
  end
end
