# frozen_string_literal: true

module EventBus
  module Preferences
    class Filter
      PRIORITY_LEVELS = [
        # [scope_type, scope_id_method, event_key]
        [:specific_scope_specific_event, true,  true],
        [:specific_scope_wildcard_event, true,  false],
        [:global_specific_event,         false, true],
        [:global_wildcard_event,          false, false]
      ].freeze

      def self.enabled?(user, event, channel)
        new(user, event, channel).enabled?
      end

      def initialize(user, event, channel)
        @user    = user
        @event   = event
        @channel = channel
      end

      def enabled?
        pref = find_preference
        return pref.enabled if pref

        # Fall back to legacy bitmask settings
        LegacyAdapter.channel_enabled?(@user, @event.event_key, @channel)
      end

      private

      def find_preference
        scope_ids = scope_candidates

        NotifyPreference
          .where(user: @user, channel: @channel)
          .where(
            "scope_type = ? AND scope_id IS NULL OR scope_id IN (?)",
            NotifyPreference::GLOBAL_SCOPE,
            scope_ids.map(&:last)
          )
          .where(event_key: [ @event.event_key, NotifyPreference::WILDCARD_KEY ])
          .order(
            Arel.sql(
              "CASE WHEN scope_type != '#{NotifyPreference::GLOBAL_SCOPE}' THEN 0 ELSE 1 END, " \
              "CASE WHEN event_key != '#{NotifyPreference::WILDCARD_KEY}' THEN 0 ELSE 1 END"
            )
          )
          .first
      end

      def scope_candidates
        candidates = []
        if @event.team
          candidates << [@event.team.class.name, @event.team.id]
        end
        if @event.sprint_id
          candidates << ["ScrumSprint", @event.sprint_id]
        end
        candidates
      end
    end
  end
end
