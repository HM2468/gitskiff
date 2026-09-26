# frozen_string_literal: true

module Dispatcher
  module Channels
    class Database
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        event   = delivery.notify_event
        payload = delivery.payload

        existing = NotifyDelivery
          .where(
            channel:       'database',
            recipient:     delivery.recipient,
            inbox_mention: delivery.inbox_mention
          )
          .where.not(id: delivery.id)
          .joins(:notify_event)
          .where(
            notify_events: {
              subject_type: event.subject_type,
              subject_id:   event.subject_id
            }
          ).first

        return if existing&.inbox_muted?

        record = existing || delivery
        record.assign_attributes(
          notify_event_id: event.id,
          status:          :delivered,
          inbox_read:      false,
          inbox_direct:    delivery.inbox_direct,
          inbox_mention:   delivery.inbox_mention,
          reason:          delivery.reason,
          repo_id:         payload['repo_id'],
          delivered_at:    Time.current
        )
        record.save!
      end

      private

      attr_reader :delivery
    end
  end
end
