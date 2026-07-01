# frozen_string_literal: true

module EventBus
  module Recipients
    class SystemNamespacePathChanged < Base
      def call
        [ User.find_by(id: event.metadata['recipient_id']) ].compact
      end
    end
  end
end
