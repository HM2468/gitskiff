module ScopeConcerns
  module PullRequest
    extend ActiveSupport::Concern
    included do
      # The team's pull requests in the repos the member reads — pull requests
      # are repository content, so the scope follows the repo scope
      # (resolve_repo_ids: the same rule as a single pull request check)
      def resolve_pull_requests
        team.pull_requests.where(repo_id: resolve_repo_ids)
      end
    end
  end
end
