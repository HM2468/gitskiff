# frozen_string_literal: true

module EventBus
  module Preferences
    # Decides whether a user channel is on for one recipient of one event:
    #   1. locked channel                 -> always on
    #   2. wildcard ('*') preference off  -> off (channel master switch)
    #   3. preference for this event key  -> its value (most specific scope wins);
    #      the key is the event's preference_key (comment.mentions_added follows
    #      comment.created)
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
        @key        = @definition[:preference_key]
      end

      def enabled?
        return false unless @definition[:available_channels].include?(@channel)
        return true if @definition[:locked_channels].include?(@channel)

        prefs  = preferences
        master = most_specific(prefs, NotifyPreference::WILDCARD_KEY)
        return false if master && !master.enabled

        pref = most_specific(prefs, @key)
        pref ? pref.enabled : @definition[:default_channels].include?(@channel)
      end

      private

      def preferences
        scoped_preferences
          .where(user: @user, channel: @channel, event_key: [ @key, NotifyPreference::WILDCARD_KEY ])
          .to_a
      end

      # Team / Sprint scoped rows override global ones
      def most_specific(prefs, event_key)
        prefs.select { |p| p.event_key == event_key }
             .min_by { |p| p.scope_type == NotifyPreference::GLOBAL_SCOPE ? 1 : 0 }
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
