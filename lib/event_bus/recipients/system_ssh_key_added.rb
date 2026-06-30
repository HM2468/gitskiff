# frozen_string_literal: true

module EventBus
  module Recipients
    # SSH key email is sent to the key owner, handled by Email channel directly.
    class SystemSshKeyAdded < Base
      def call
        key = subject
        return [] unless key&.user

        [ key.user ]
      end
    end
  end
end
