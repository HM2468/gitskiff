# frozen_string_literal: true

module EventBus
  module Preferences
    # Signed, non-expiring token for the one-click email unsubscribe link:
    # it names one (user, event_key) pair and nothing else.
    module UnsubscribeToken
      PURPOSE = :notify_unsubscribe

      def self.generate(user, event_key)
        verifier.generate({ 'user_id' => user.id, 'event_key' => event_key }, purpose: PURPOSE)
      end

      # => [user, event_key] or nil when the token is invalid / stale
      def self.resolve(token)
        data = verifier.verified(token.to_s, purpose: PURPOSE)
        return unless data.is_a?(Hash)

        user      = User.find_by(id: data['user_id'])
        event_key = data['event_key']
        return unless user && Registry.fetch(event_key)

        [ user, event_key ]
      end

      # An unsubscribe link only makes sense where email can be switched off
      def self.available?(event_key)
        definition = Registry.fetch(event_key)
        definition.present? && definition[:available_channels].include?('email') &&
          !definition[:locked_channels].include?('email')
      end

      def self.verifier
        Rails.application.message_verifier(PURPOSE)
      end
    end
  end
end
