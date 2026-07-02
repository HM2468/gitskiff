# frozen_string_literal: true

module EventBus
  module Serializers
    class TeamMemberSerializer < Base
      private

      def build_subject
        member_user_id = event.metadata['member_user_id']
        action         = event.metadata['action']
        member_user    = User.find_by(id: member_user_id)
        {
          'type'           => 'TeamMember',
          'action'         => action,
          'member_user_id' => member_user_id,
          'member_user'    => Entities::UserEntity.build(member_user, team: event.team)
        }
      end
    end
  end
end
