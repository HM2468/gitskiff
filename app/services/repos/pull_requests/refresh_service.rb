# frozen_string_literal: true

module PullRequests
  class RefreshService < ::BaseService
    attr_reader :oldrev, :newrev, :ref
    attr_reader :branch_name

    def call(oldrev, newrev, ref, force_push = nil)
      @oldrev, @newrev, @ref = oldrev, newrev, ref
      @branch_name = Gitskiff::Git.branch_name(ref)

      return unless update_to_branch?

      # Close pull requests
      local_pull_requests.select do |pull_request|
        head_sha = pull_request.diff_refs.head_sha
        next unless head_sha && last_push_commit_ids.include?(head_sha)

        pull_request.merge_by_things = PullRequest::COMMIT_MERGE

        merge_commit = last_push_commits.find { |commit| commit.parent_ids.include?(head_sha) }
        merge_commit_id = merge_commit&.id || head_sha
        pull_request.merge_by_commit(current_user.id, merge_commit_id)

        pull_request.destroy_source_branch
      end

      is_force_push = force_push.nil? ? repo.repository.force_push?(oldrev, newrev) : force_push

      remote_pull_requests.each do |pull_request|
        pull_request.fetch_ref!
        ::PullRequests::ReloadDiffsService.new(pull_request, current_user.id).call(is_force_push:)
      end

      local_pull_requests.each do |pull_request|
        ::PullRequests::ReloadDiffsService.new(pull_request, current_user.id).call(log: false, review: false, branch_type: 'target_branch_changed')
      end
    end

    private

    def update_to_branch?
      Gitskiff::Git.branch_ref?(ref) && !Gitskiff::Git.blank_ref?(oldrev) && !Gitskiff::Git.blank_ref?(newrev)
    end

    def last_push_commits
      @last_push_commits ||= repository.commits_between(oldrev, newrev)
    end

    def last_push_commit_ids
      @last_push_commit_ids ||= last_push_commits.map(&:id)
    end

    def remote_pull_requests
      PullRequest.where(source_repo: repo.id, source_branch: branch_name).opened
    end

    def local_pull_requests
      PullRequest.where(repo_id: repo.id, target_branch: branch_name).opened
    end
  end
end
