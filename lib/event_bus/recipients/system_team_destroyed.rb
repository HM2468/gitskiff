# frozen_string_literal: true

module EventBus
  module Recipients
    class SystemTeamDestroyed < Base
      def call
        [ User.find_by(id: event.metadata['owner_id']) ].compact
      end
    end
  end
end
