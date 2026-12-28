# frozen_string_literal: true

module EventBus
  module Serializers
    class Base
      def initialize(event)
        @event = event
      end

      def call
        {
          'event'       => event.event_key,
          'event_id'    => event.id,
          'occurred_at' => event.occurred_at.iso8601,
          'actor'       => build_actor,
          'team'        => build_team,
          'metadata'    => event.metadata || {},
          'subject'     => build_subject
        }
      end

      private

      attr_reader :event

      def build_actor
        Entities::UserEntity.build(event.actor)
      end

      def build_team
        Entities::TeamEntity.build(event.team)
      end

      # Subclasses override this to provide domain-specific subject data.
      def build_subject
        nil
      end
    end
  end
end
