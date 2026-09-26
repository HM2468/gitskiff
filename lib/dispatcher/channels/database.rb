# frozen_string_literal: true

module Dispatcher
  module Channels
    # In-app inbox. One row per (recipient, subject, mention flag): a newer
    # event on the same subject refreshes the existing row, and the new
    # delivery is marked skipped so the inbox never shows duplicates.
    class Database
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        existing = thread_row
        raise SkipDelivery, "muted thread ##{existing.id}" if existing&.inbox_muted?

        merge_into(existing) if existing
        EventBus::InboxBroadcaster.changed(delivery.recipient)
        raise SkipDelivery, "merged into ##{existing.id}" if existing
      end

      private

      attr_reader :delivery

      def merge_into(existing)
        existing.update!(
          notify_event_id: delivery.notify_event_id,
          payload:         delivery.__getobj__.payload,
          inbox_read:      false,
          inbox_direct:    existing.inbox_direct || delivery.inbox_direct,
          reason:          delivery.reason,
          repo_id:         delivery.repo_id,
          delivered_at:    Time.current
        )
      end

      def thread_row
        event = delivery.notify_event
        return nil if event.subject_id.blank?

        NotifyDelivery
          .database_inbox(delivery.recipient)
          .where(inbox_mention: delivery.inbox_mention)
          .where.not(id: delivery.id)
          .joins(:notify_event)
          .where(notify_events: { subject_type: event.subject_type, subject_id: event.subject_id })
          .order(id: :desc)
          .first
      end
    end
  end
end
