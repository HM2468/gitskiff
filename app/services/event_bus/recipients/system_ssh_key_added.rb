# frozen_string_literal: true

module EventBus
  module Recipients
    # SSH key email is sent to the key owner, handled by Email channel directly.
    class SystemSshKeyAdded < Base
      private

      def collect
        add(subject&.user, 'account')
      end

      def exclude_actor? = false
    end
  end
end
