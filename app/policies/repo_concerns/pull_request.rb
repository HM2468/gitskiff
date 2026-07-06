module RepoConcerns
  module PullRequest
    extend ActiveSupport::Concern
    included do
      def read_pull_request!
        return true if @repo.visibility_public?
        return true if pro_contest?

        team_gate!(:read_pull_request!, @repo.visibility) { repo_reporter? || is_owner! }
      end

      def update_pull_request!
        return false if @repo.archived?
        return true if @repo.visibility_public? && (repo_master? || is_owner!)

        team_gate!(:modify_pull_request!, @repo.visibility) { repo_master? || is_owner! }
      end

      alias :modify_pull_request! :update_pull_request!

      def create_pull_request!(can_create = repo_developer?)
        return false if @repo.archived?
        return false if @user.blank?
        return true if @repo.visibility_public?
        return true if pro_contest?

        team_gate!(:create_pull_request!, @repo.visibility) { is_owner? || can_create }
      end

      alias :write_pull_request! :create_pull_request!

      def merge_pull_request!
        return false if @repo.archived?
        return true if @repo.visibility_public? && repo_developer?

        team_gate!(:merge_pull_request!) { repo_developer? }
      end

      alias :accept_pr! :merge_pull_request!

      def close_pull_request!
        return false if @repo.archived?
        return true if @repo.visibility_public? && (repo_master? || repo_admin?)

        team_gate!(:close_pull_request!, @repo.visibility) { repo_master? || repo_admin? }
      end
    end
  end
end
