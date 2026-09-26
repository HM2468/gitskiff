# frozen_string_literal: true

module EventBus
  module Preferences
    # Decides whether a user channel is on for one recipient of one event:
    #   1. locked channel                 -> always on
    #   2. preference for this event key  -> its value (most specific scope wins)
    #   3. wildcard ('*') preference off  -> off (master switch can only mute)
    #   4. otherwise                      -> on when the channel is a default channel
    class Filter
      def self.enabled?(user, event, channel)
        new(user, event, channel).enabled?
      end

      def initialize(user, event, channel)
        @user       = user
        @event      = event
        @channel    = channel
        @definition = Registry.fetch!(event.event_key)
      end

      def enabled?
        return false unless @definition[:available_channels].include?(@channel)
        return true if @definition[:locked_channels].include?(@channel)

        default = @definition[:default_channels].include?(@channel)
        pref    = find_preference
        return default unless pref
        return pref.enabled unless pref.event_key == NotifyPreference::WILDCARD_KEY

        pref.enabled && default
      end

      private

      def find_preference
        scoped_preferences
          .where(user: @user, channel: @channel, event_key: [ @event.event_key, NotifyPreference::WILDCARD_KEY ])
          .order(
            Arel.sql(
              "CASE WHEN scope_type != '#{NotifyPreference::GLOBAL_SCOPE}' THEN 0 ELSE 1 END, " \
              "CASE WHEN event_key != '#{NotifyPreference::WILDCARD_KEY}' THEN 0 ELSE 1 END"
            )
          )
          .first
      end

      def scoped_preferences
        scope_candidates.reduce(NotifyPreference.global) do |rel, (type, id)|
          rel.or(NotifyPreference.for_scope(type, id))
        end
      end

      def scope_candidates
        candidates = []
        candidates << [ 'Team', @event.team_id ] if @event.team_id
        candidates << [ 'Sprint', @event.sprint_id ] if @event.sprint_id
        candidates
      end
    end
  end
end
