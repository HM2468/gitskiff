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
            to:           addresses(event),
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

      # system.email_binding goes to the address being bound / unbound (and the
      # account's security address), as listed by Email#send_email_notify;
      # security events go to the recipient's security address, every other
      # event to the notification address (the email roles, Email)
      def addresses(event)
        if event.event_key == 'system.email_binding'
          return Array(delivery.payload.dig('metadata', 'email_addresses')).presence
        end

        recipient = delivery.recipient
        return unless recipient.respond_to?(:notification_email_address)

        if EventBus::Registry.fetch(event.event_key)&.dig(:security)
          [ recipient.security_email_address ]
        else
          [ recipient.notification_email_address ]
        end
      end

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
