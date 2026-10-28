module RepoConcerns
  module PullRequest
    extend ActiveSupport::Concern
    included do
      def read_pull_request!
        return true if @repo.visibility_public?

        team_gate!(:read_pull_request!, @repo.visibility) { repo_reporter? || is_owner! }
      end

      # Editing / closing someone's pull request: maintainer and above
      # (PullRequestPolicy#update! adds the author)
      def update_pull_request!
        return false if @repo.archived?

        access_at_least?(RepoMember::MAINTAINER)
      end

      alias :modify_pull_request! :update_pull_request!

      def create_pull_request!(can_create = repo_developer?)
        return false if @repo.archived?
        return false if @user.blank?
        return true if @repo.visibility_public?

        team_gate!(:create_pull_request!, @repo.visibility) { is_owner? || can_create }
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
