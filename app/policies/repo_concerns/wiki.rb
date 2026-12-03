module RepoConcerns
  # The repository wiki follows the repository access ladder
  # (docs/repo_permissions.md): Repo Viewer reads, Repo Developer creates
  # pages and edits the pages they created (WikiNode#creator_id), Repo
  # Maintainer edits every page, wiki settings are a repository settings page
  # (Repo Admin). The team role's Knowledge Base bits play no part here.
  module Wiki
    extend ActiveSupport::Concern
    included do
      def read_wiki!
        read!
      end

      # Creating a page: Repo Developer and above
      def write_wiki!
        return false if @repo.archived?

        access_at_least?(RepoMember::DEVELOPER)
      end

      # Editing a page: Repo Maintainer and above, or its creator (the
      # caller's block) with Repo Developer
      def update_wiki!
        return false if @repo.archived?

        access_at_least?(RepoMember::MAINTAINER) ||
          (block_given? && access_at_least?(RepoMember::DEVELOPER) && yield)
      end

      # Deleting a page: the same rule as editing it
      def destroy_wiki!
        return false if @repo.archived?

        access_at_least?(RepoMember::MAINTAINER) ||
          (block_given? && access_at_least?(RepoMember::DEVELOPER) && yield)
      end

      # Wiki settings: a repository settings page
      def admin_wiki!
        setting!
      end
    end
  end
end
