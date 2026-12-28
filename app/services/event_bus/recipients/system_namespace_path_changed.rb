# frozen_string_literal: true

module EventBus
  module Recipients
    class SystemNamespacePathChanged < Base
      private

      def collect
        add(metadata_user('recipient_id'), 'account')
      end

      def exclude_actor? = false
    end
  end
end
