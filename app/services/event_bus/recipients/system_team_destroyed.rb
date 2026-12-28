# frozen_string_literal: true

module EventBus
  module Recipients
    class SystemTeamDestroyed < Base
      private

      def collect
        add(metadata_user('owner_id'), 'owner')
      end

      def exclude_actor? = false
    end
  end
end
