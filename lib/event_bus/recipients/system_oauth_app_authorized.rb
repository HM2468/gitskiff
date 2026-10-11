# frozen_string_literal: true

module EventBus
  module Recipients
    class SystemOauthAppAuthorized < Base
      private

      def collect
        add(metadata_user('user_id'), 'account')
      end

      def exclude_actor? = false
    end
  end
end
