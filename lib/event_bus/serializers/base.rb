# frozen_string_literal: true

module EventBus
  module Serializers
    class Base
      def initialize(event)
        @event = event
      end

      def call
        {
          event:      event.event_key,
          event_id:   event.id,
          occurred_at: event.occurred_at.iso8601,
          actor:      serialize_actor,
          subject:    serialize_subject,
          team:       serialize_team,
          sprint_id:  event.sprint_id,
          metadata:   event.metadata
        }
      end

      private

      attr_reader :event

      def serialize_actor
        actor = event.actor
        return nil unless actor
        {
          id:       actor.id,
          name:     actor.name,
          username: actor.username
        }
      end

      def serialize_subject
        subject = event.subject
        return nil unless subject
        {
          type: subject.class.name,
          id:   subject.id
        }
      end

      def serialize_team
        team = event.team
        return nil unless team
        {
          id:   team.id,
          name: team.name,
          path: team.path
        }
      end
    end
  end
end
