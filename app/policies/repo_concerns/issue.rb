module RepoConcerns
  # Repo issues. Reading follows the repo; creating and editing (attributes
  # and content) need write access to the repo (developer and above), deleting
  # needs admin access — or, through TicketPolicy, being the issue's author.
  # The level is User#repo_access_level: team role, explicit repo_members
  # grant or ownership — never participation, and never public visibility
  # alone.
  module Issue
    extend ActiveSupport::Concern
    included do
      def read_ticket!
        return true if @repo.visibility_public?

        team_gate!(:read_ticket!, @repo.visibility) do
          is_owner! || repo_reporter? || (team_namespace? && TeamPolicy.new(@user, @team).global_read_repo?(@repo.visibility))
        end
      end

      alias :ticket_read! :read_ticket!

      def create_ticket!
        issue_access?(RepoMember::DEVELOPER)
      end

      alias :write_ticket!   :create_ticket!
      alias :ticket_create!  :create_ticket!

      # The caller's block may grant it too (CommentPolicy: deleting a comment
      # on the issue, by its author)
      def destroy_ticket!
        issue_access?(RepoMember::ADMIN) || (block_given? && yield)
      end

      alias :delete_ticket!   :destroy_ticket!
      alias :ticket_destroy!  :destroy_ticket!

      def update_ticket!
        issue_access?(RepoMember::DEVELOPER)
      end

      alias :ticket_update!        :update_ticket!
      alias :modify_ticket!        :update_ticket!
      alias :write_ticket_sidebar! :update_ticket!
      alias :update_ticket_sidebar! :update_ticket!

      def update_ticket_main!
        issue_access?(RepoMember::DEVELOPER)
      end

      alias :ticket_update_main! :update_ticket_main!
      alias :modify_ticket_main! :update_ticket_main!

      # A team member locked by the team keeps no rights on its repos, whatever
      # their role maps to
      def issue_access?(level)
        return false unless @user.is_a?(User)
        return false if team_namespace? && @user.team_member(@team)&.active? == false

        @user.repo_access_level(@repo) >= level
      end
      private :issue_access?
    end
  end
end
