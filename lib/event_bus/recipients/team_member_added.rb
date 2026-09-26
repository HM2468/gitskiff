# frozen_string_literal: true

module EventBus
  module Recipients
    class TeamMemberAdded < Base
      private

      def collect
        add(metadata_user('member_user_id'), 'member')
      end
    end
  end
end
