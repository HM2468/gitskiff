module RepoConcerns
  # Tickets of a repository — the issues of a personal repository and the
  # team tickets bound to a team repository alike — follow the repository
  # access level alone (User#repo_access_level: the team role's repository
  # role, an explicit repo_members grant or ownership — never participation,
  # and never the team's ticket bits): reading needs Repo Viewer (a public
  # repository takes it from anyone), creating and editing (attributes and
  # content) Repo Developer, deleting and linking / unlinking Repo Maintainer.
  module Issue
    extend ActiveSupport::Concern
    included do
      def read_ticket!
        return true if @repo.visibility_public?

        access_at_least?(RepoMember::READER)
      end

      alias :ticket_read! :read_ticket!

      def create_ticket!
        access_at_least?(RepoMember::DEVELOPER)
      end

      alias :write_ticket!   :create_ticket!
      alias :ticket_create!  :create_ticket!

      # Repo Maintainer and above; the caller's block may grant it too
      # (TicketPolicy: the ticket's author while they still read the
      # repository, CommentPolicy: a comment's author)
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

      # Linking a team ticket to the repository, or unlinking it from it
      # (Tickets::UpdateService); filing a ticket into the repository stays
      # with create_ticket!
      def bind_ticket!
        access_at_least?(RepoMember::MAINTAINER)
      end
    end
  end
end
