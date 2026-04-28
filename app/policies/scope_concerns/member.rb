module ScopeConcerns
  module Member
    extend ActiveSupport::Concern
    included do
      def resolve_members
        if member_role.global_read_member?
          team.members
        else
          ::TeamMember.none
        end
      end
    end
  end
end
