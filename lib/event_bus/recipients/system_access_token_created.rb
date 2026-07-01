# frozen_string_literal: true

module EventBus
  module Recipients
    class SystemAccessTokenCreated < Base
      def call
        [ User.find_by(id: event.metadata['user_id']) ].compact
      end
    end
  end
end
