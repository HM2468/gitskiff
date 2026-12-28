module RepoConcerns
  module PullRequest
    extend ActiveSupport::Concern
    # Pull request actions follow the repo access ladder (docs/design/repo_permissions.md):
    # reading goes with reading the repository, opening and merging into an
    # unprotected branch need Developer, editing / closing someone else's
    # pull request needs Maintainer. The team role has no pull request bits;
    # protected branches are decided by their protection policy.
    included do
      def read_pull_request!
        read_repo!
      end

      # Editing / closing someone's pull request: maintainer and above
      # (PullRequestPolicy#update! adds the author)
      def update_pull_request!
        return false if @repo.archived?

        access_at_least?(RepoMember::MAINTAINER)
      end

      alias :modify_pull_request! :update_pull_request!

      # Opening a pull request: developer and above. A public repository takes
      # them from anyone signed in.
      def create_pull_request!
        return false if @repo.archived?
        return false if @user.blank?
        return true if @repo.visibility_public?

        access_at_least?(RepoMember::DEVELOPER)
      end

      alias :write_pull_request! :create_pull_request!

      # Merging into an unprotected branch: write access (developer and above).
      # Protected branches are decided by their protection policy
      # (PullRequestPolicy#merge!).
      def merge_pull_request!
        return false if @repo.archived?

        access_at_least?(RepoMember::DEVELOPER)
      end

      alias :accept_pr! :merge_pull_request!

      def close_pull_request!
        return false if @repo.archived?

        access_at_least?(RepoMember::MAINTAINER)
      end
    end
  end
end
