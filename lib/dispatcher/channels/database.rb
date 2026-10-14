# frozen_string_literal: true

module Dispatcher
  module Channels
    # In-app inbox. One row per (recipient, subject, mention flag): a newer
    # event on the same subject refreshes the existing row, and the new
    # delivery is marked skipped so the inbox never shows duplicates.
    #
    # Deliveries of one thread are serialized with an advisory lock, and a
    # delivery that starts a thread is marked delivered before the lock is
    # released: otherwise two concurrent events on one subject would both find
    # no row and both create one.
    class Database
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        existing = NotifyDelivery.transaction do
          lock_thread
          thread_row.tap do |row|
            if row.nil?
              delivery.update!(status: :delivered, delivered_at: Time.current)
            elsif !row.inbox_muted?
              merge_into(row)
            end
          end
        end
        raise SkipDelivery, "muted thread ##{existing.id}" if existing&.inbox_muted?

        EventBus::InboxBroadcaster.changed(delivery.recipient)
        raise SkipDelivery, "merged into ##{existing.id}" if existing
      end

      private

      attr_reader :delivery

      # Transaction-scoped; a hashtext collision only serializes two unrelated threads
      def lock_thread
        event = delivery.notify_event
        return if event.subject_id.blank?

        key = [ delivery.recipient_id, event.subject_type, event.subject_id, delivery.inbox_mention ].join(':')
        NotifyDelivery.connection.execute(
          NotifyDelivery.sanitize_sql_array([ 'SELECT pg_advisory_xact_lock(hashtext(?))', key ])
        )
      end

      def merge_into(existing)
        existing.update!(
          notify_event_id: delivery.notify_event_id,
          payload:         delivery.__getobj__.payload,
          inbox_read:      false,
          inbox_direct:    existing.inbox_direct || delivery.inbox_direct,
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
