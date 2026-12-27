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
        @branch_name = GitObject.branch_name(ref)

        return unless branch_push?

        finalize_pending_merges
        close_merged_prs
        is_force_push = force_push.nil? ? repository.force_push?(oldrev, newrev) : force_push
        reload_source_prs(is_force_push)
        reload_target_prs
      end

      private

      def branch_push?
        GitObject.branch_ref?(@ref) &&
          !GitObject.blank_ref?(@oldrev) &&
          !GitObject.blank_ref?(@newrev)
      end

      def push_commits
        @push_commits ||= repository.commits_between(@oldrev, @newrev)
      end

      # Merges made here whose own finalization has not happened (yet): first,
      # so their merge commit is not taken for an outside merge below
      def finalize_pending_merges
        pending = repo.pull_requests.where(target_branch: @branch_name)
                      .joins(:pr_info).where.not(pr_infos: { merge_intent: nil })
        return if pending.empty?

        pushed = push_commits.map(&:id).to_set
        pending.each do |pr|
          next unless pushed.include?(pr.pr_info.merge_intent&.fetch('tip'))

          ::PullRequests::FinalizeMergeService.new(PullRequest.find(pr.id)).call
        end
      end

      # Close PRs whose head commit appears in the push range (merged outside the platform).
      def close_merged_prs
        prs = prs_targeting_source_branch.to_a
        return if prs.empty?

        pushed = push_commits.map(&:id).to_set
        prs.each do |pr|
          head_sha = pr.diff_refs.head_sha
          next unless head_sha && pushed.include?(head_sha)
          next if pr.pr_info&.merge_intent.present?

          merge_outside_merged_pr(pr, head_sha)
        end
      end

      # A merge commit that took the head in as a side parent brought exactly
      # itself over its first parent; a fast-forward brought oldrev..head, not
      # what the same push stacked on the head
      def merge_outside_merged_pr(pull_request, head_sha)
        merge = push_commits.find { |c| c.parent_ids.drop(1).include?(head_sha) }
        base, tip = merge ? [ merge.parent_ids.first, merge.id ] : [ @oldrev, head_sha ]

        ::PullRequests::MergeIntent.record!(pull_request, base:, tip:, method: PullRequest::AUTO_MERGE,
                                                          user_id: current_user.id)
        ::PullRequests::FinalizeMergeService.new(pull_request).call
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
        repo.pull_requests.where(source_branch: @branch_name).opened
      end

      # PRs where this repo/branch is the target (affects diffs).
      def prs_targeting_source_branch
        PullRequest.where(repo_id: repo.id, target_branch: @branch_name).opened
      end
    end
  end
end
