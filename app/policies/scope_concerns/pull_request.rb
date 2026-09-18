module ScopeConcerns
  module PullRequest
    extend ActiveSupport::Concern
    included do
      def resolve_pull_requests
        return team.pull_requests if member_role.global_read_pull_request?
        return ::PullRequest.none unless member_role.read_pull_request?
        team.pull_requests.where(repo_id: resolve_repo_ids)
      end

      def resolve_repo_pull_requests(repo)
        return repo.pull_requests if repo.visibility_public?
        return ::PullRequest.none unless member_role
        return repo.pull_requests if member_role.global_read_pull_request?
        return repo.pull_requests if repo.visibility_internal? && member_role.global_read_internal_source_repo?
        return ::PullRequest.none unless member_role.read_pull_request?
        repo.pull_requests
      end
    end
  end
end
