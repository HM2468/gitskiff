# frozen_string_literal: true

module EventBus
  module Recipients
    class TeamMemberRoleChanged < Base
      def call
        member_user_id = event.metadata["member_user_id"]
        return [] unless member_user_id

        user = User.find_by(id: member_user_id)
        filter([ user ])
      end
    end
  end
end
