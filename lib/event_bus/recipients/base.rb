# frozen_string_literal: true

module EventBus
  module Recipients
    class Base
      def initialize(event)
        @event = event
      end

      def call
        raise NotImplementedError, "#{self.class}#call is not implemented"
      end

      private

      attr_reader :event

      def actor
        event.actor
      end

      def subject
        event.subject
      end

      # Remove actor and deduplicate
      def filter(users)
        users.compact.uniq.reject { |u| u.id == actor&.id }
      end
    end
  end
end
