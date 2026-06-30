# frozen_string_literal: true

module Dispatcher
  module Channels
    class Database
      def initialize(delivery)
        @delivery = delivery
      end

      def deliver!
        event = delivery.notify_event

        UserNotification.create!(
          user:              delivery.recipient,
          actor_id:          event.actor_id,
          target_type:       event.subject_type,
          target_id:         event.subject_id.to_s,
          repo_id:           repo_id_from(event),
          noti_type:         event.event_key,
          message:           build_message(event),
          read:              false,
          unread:            true,
          participating:     false,
          notify_event_id:   event.id,
          notify_delivery_id: delivery.id
        )
      end

      private

      attr_reader :delivery

      def build_message(event)
        payload = delivery.payload
        actor_name = payload.dig("actor", "name") || "Someone"
        "#{actor_name} triggered #{event.event_key}"
      end

      def repo_id_from(event)
        subject = event.subject
        return subject.repo_id if subject.respond_to?(:repo_id)
        return subject.repo&.id if subject.respond_to?(:repo)
        nil
      end
    end
  end
end
