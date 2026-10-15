# frozen_string_literal: true

module Dispatcher
  module Channels
    class Email
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        raise SkipDelivery, 'mail disabled by system setting' unless SystemSetting.enabled?(:mail)
        raise SkipDelivery, 'recipient has no email' if delivery.recipient.try(:email).blank?

        presentation = delivery.payload['presentation']
        raise ArgumentError, "No presentation for event: #{delivery.notify_event.event_key}" unless presentation

        event = delivery.notify_event
        Dispatcher::Mailer
          .with(
            recipient:    delivery.recipient,
            presentation:,
            event_key:    event.event_key,
            delivery_id:  delivery.id,
            thread:       thread_key(event),
            list:         event.repo&.path_with_namespace
          )
          .event_notification
          .deliver_now
      end

      private

      attr_reader :delivery

      # Mails about one ticket / pull request share a thread, comments join the
      # thread of what they were made on. Account notices (system) stand alone.
      def thread_key(event)
        return if EventBus::Registry.fetch(event.event_key)&.dig(:category) == 'system'

        type, id = event.subject_type, event.subject_id
        if type == 'Comment' && (comment = event.subject)
          type, id = comment.target_type, comment.target_id
        end
        "#{type.underscore.dasherize}-#{id}" if type.present? && id.present?
      end
    end
  end
end
