module RepoConcerns
  # Repo issues. Reading follows the repo (Repo Viewer and above, plus the
  # team ticket read bit through TeamPolicy#team_gate!); creating and editing
  # (attributes and content) need Repo Developer, deleting Repo Maintainer —
  # or, through TicketPolicy, being the issue's author. The level is
  # User#repo_access_level: team role, explicit repo_members grant or
  # ownership — never participation, and never public visibility alone.
  module Issue
    extend ActiveSupport::Concern
    included do
      def read_ticket!
        return true if @repo.visibility_public?

        team_gate!(:read_ticket!, @repo.visibility) { access_at_least?(RepoMember::READER) }
      end

      alias :ticket_read! :read_ticket!

      def create_ticket!
        access_at_least?(RepoMember::DEVELOPER)
      end

      alias :write_ticket!   :create_ticket!
      alias :ticket_create!  :create_ticket!

      # Repo Maintainer and above; the caller's block may grant it too
      # (TicketPolicy: the issue's author, CommentPolicy: a comment's author)
      def destroy_ticket!
        access_at_least?(RepoMember::MAINTAINER) || (block_given? && yield)
      end

      alias :delete_ticket!   :destroy_ticket!
      alias :ticket_destroy!  :destroy_ticket!

      def update_ticket!
        access_at_least?(RepoMember::DEVELOPER)
      end

      alias :ticket_update!        :update_ticket!
      alias :modify_ticket!        :update_ticket!
      alias :write_ticket_sidebar! :update_ticket!
      alias :update_ticket_sidebar! :update_ticket!

      def update_ticket_main!
        access_at_least?(RepoMember::DEVELOPER)
      end

      alias :ticket_update_main! :update_ticket_main!
      alias :modify_ticket_main! :update_ticket_main!
    end
  end
end
