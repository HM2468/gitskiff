# frozen_string_literal: true

module EventBus
  module Preferences
    # Reads and writes one user's global notification preferences.
    # Only deviations from the Registry defaults are stored; setting a cell back
    # to its default deletes the row.
    class UserSettings
      InvalidCell = Class.new(StandardError)

      Cell = Struct.new(:event_key, :channel, :enabled, :default, :locked, keyword_init: true)

      attr_reader :user

      def initialize(user)
        @user = user
      end

      # Channels that have a column in the matrix
      def channels
        Registry::USER_CHANNELS
      end

      # Master switch: off only when a '*' row says so
      def master_enabled?(channel)
        pref = rows[[ NotifyPreference::WILDCARD_KEY, channel ]]
        pref.nil? || pref.enabled
      end

      # [[category, [[event_key, { channel => Cell or nil }], ...]], ...]
      # nil = the channel does not exist for that event
      def matrix
        Registry.user_configurable_keys
          .group_by { |key| Registry.fetch!(key)[:category] }
          .map { |category, keys| [ category, keys.map { |key| [ key, cells_for(key) ] } ] }
      end

      def update!(event_key, channel, enabled)
        return update_master!(channel, enabled) if event_key == NotifyPreference::WILDCARD_KEY

        cell = cells_for(event_key)[channel]
        raise InvalidCell, "#{event_key}/#{channel} is not configurable" if cell.nil? || cell.locked

        enabled == cell.default ? delete_row(event_key, channel) : write_row(event_key, channel, enabled)
      end

      # Removes every global preference ("restore defaults")
      def reset!
        global_rows.delete_all
        @rows = nil
      end

      # One-click email unsubscribe for a single event
      def unsubscribe!(event_key)
        update!(event_key, 'email', false)
      end

      private

      def cells_for(event_key)
        definition = Registry.fetch!(event_key)
        available  = Registry.user_channels_for(event_key)
        channels.index_with do |channel|
          next unless available.include?(channel)

          default = definition[:default_channels].include?(channel)
          locked  = definition[:locked_channels].include?(channel)
          pref    = rows[[ event_key, channel ]]
          Cell.new(event_key:, channel:, default:, locked:,
                   enabled: locked || (pref ? pref.enabled : default))
        end
      end

      def update_master!(channel, enabled)
        raise InvalidCell, "unknown channel #{channel}" unless channels.include?(channel)

        # The master switch can only mute, so "on" is the default (no row)
        enabled ? delete_row(NotifyPreference::WILDCARD_KEY, channel) : write_row(NotifyPreference::WILDCARD_KEY, channel, false)
      end

      def write_row(event_key, channel, enabled)
        row = global_rows.find_or_initialize_by(event_key:, channel:)
        row.update!(enabled:)
        @rows = nil
      end

      def delete_row(event_key, channel)
        global_rows.where(event_key:, channel:).delete_all
        @rows = nil
      end

      def global_rows
        NotifyPreference.global.where(user:)
      end

      def rows
        @rows ||= global_rows.index_by { |p| [ p.event_key, p.channel ] }
      end
    end
  end
end
