# frozen_string_literal: true

module EventBus
  module Recipients
    # Resolvers return [[user, reason], ...]. Subclasses implement #collect and
    # call #add in priority order: a user added twice keeps the first reason.
    class Base
      REASONS = %w[mentioned assignee reviewer author replied collaborator member owner account].freeze

      # Reasons that count as "addressed to me" in the inbox
      DIRECT_REASONS = %w[mentioned assignee reviewer].freeze

      def initialize(event)
        @event = event
      end

      def call
        @recipients = {}
        collect
        @recipients.delete(actor.id) if exclude_actor? && actor
        @recipients.values
      end

      private

      attr_reader :event

      def collect; end

      def add(users, reason)
        raise ArgumentError, "Unknown recipient reason: #{reason}" unless REASONS.include?(reason)

        Array(users).compact.each { |u| @recipients[u.id] ||= [ u, reason ] }
      end

      # Account notices go to the user even when they triggered the change.
      def exclude_actor? = true

      def actor
        event.actor
      end

      def subject
        event.subject
      end

      def metadata_user(key)
        id = event.metadata[key]
        id && User.find_by(id:)
      end
    end
  end
end
