# frozen_string_literal: true

module EventBus
  module Recipients
    # Everyone who belongs to the repo: the team members (team repos) or the
    # owner (personal repos), plus the direct repo members.
    class RepoReleaseCreated < Base
      private

      def collect
        add(subject&.repo&.can_assignee_users, 'member')
      end
    end
  end
end
