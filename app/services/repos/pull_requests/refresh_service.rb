# frozen_string_literal: true

module Repos
  module PullRequests
    # Processes a post-receive push event and updates all open pull requests
    # that reference the pushed branch (as source or target).
    #
    # For source-branch updates: detects commits that were already merged via
    # fast-forward and closes those PRs; reloads diffs for remaining open PRs.
    # For target-branch updates: reloads diffs with the target-branch-changed flag.
    #
    # Usage:
    #   Repos::PullRequests::RefreshService.new(repo, user).call(oldrev, newrev, ref, force_push)
    class RefreshService < Service::RepoBase
      def call(oldrev, newrev, ref, force_push = nil)
        @oldrev = oldrev
        @newrev = newrev
        @ref    = ref
        @branch_name = Gitskiff::Git.branch_name(ref)

        return unless branch_push?

        close_merged_prs
        is_force_push = force_push.nil? ? repository.force_push?(oldrev, newrev) : force_push
        reload_source_prs(is_force_push)
        reload_target_prs
      end

      private

      def branch_push?
        Gitskiff::Git.branch_ref?(@ref) &&
          !Gitskiff::Git.blank_ref?(@oldrev) &&
          !Gitskiff::Git.blank_ref?(@newrev)
      end

      # Close PRs whose head commit appears in the push range (merged outside the platform).
      def close_merged_prs
        push_commit_ids = repository.commits_between(@oldrev, @newrev).map(&:id)

        prs_targeting_source_branch.each do |pr|
          head_sha = pr.diff_refs.head_sha
          next unless head_sha && push_commit_ids.include?(head_sha)

          pr.merge_by_things = PullRequest::COMMIT_MERGE
          merge_commit_id    = repository.commits_between(@oldrev, @newrev)
                                         .find { |c| c.parent_ids.include?(head_sha) }
                                         &.id || head_sha
          pr.merge_by_commit(current_user.id, merge_commit_id)
          pr.destroy_source_branch
        end
      end

      def reload_source_prs(force_push)
        prs_with_source_branch.each do |pr|
          pr.fetch_ref!
          Repos::PullRequests::ReloadDiffsService.new(pr, current_user.id).call(is_force_push: force_push)
        end
      end

      def reload_target_prs
        prs_targeting_source_branch.each do |pr|
          Repos::PullRequests::ReloadDiffsService.new(pr, current_user.id).call(
            log: false, review: false, branch_type: 'target_branch_changed'
          )
        end
      end

      # PRs where this repo/branch is the source (incoming push).
      def prs_with_source_branch
        PullRequest.where(source_repo: repo.id, source_branch: @branch_name).opened
      end

      # PRs where this repo/branch is the target (affects diffs).
      def prs_targeting_source_branch
        PullRequest.where(repo_id: repo.id, target_branch: @branch_name).opened
      end
    end
  end
end
