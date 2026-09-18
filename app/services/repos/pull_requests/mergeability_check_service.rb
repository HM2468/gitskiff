# frozen_string_literal: true

module Repos
  module PullRequests
    # Checks whether a pull request can be merged automatically.
    #
    # Writes the result to the pull request's merge_commit_sha and state fields:
    #   - mergeable: pre-merge succeeded, merge_commit_sha set
    #   - resolveable: conflicts exist but can be resolved in the UI
    #   - unmergeable: cannot be merged (missing base SHA or unresolvable conflict)
    #
    # Usage:
    #   Repos::PullRequests::MergeabilityCheckService.new(pull_request).call
    class MergeabilityCheckService
      LockError = Class.new(StandardError)

      delegate :repo, to: :@pull_request
      delegate :repository, to: :repo

      def initialize(pull_request)
        @pull_request = pull_request
      end

      def call
        pull_request.mark_as_unchecked!

        if pull_request.diff_refs.base_sha.blank?
          pull_request.mark_as_unmergeable!
        elsif (sha = pre_merge_to_ref)
          pull_request.update_column(:merge_commit_sha, sha)
          pull_request.mark_as_mergeable!
        else
          check_resolvable
        end
      rescue Repos::PullRequests::Conflicts::BaseService::ValidationError
        pull_request.mark_as_unmergeable!
      rescue LockError
        # PG lock timeout — silently skip; the next push will re-trigger the check.
      end

      private

      attr_reader :pull_request

      def pre_merge_to_ref
        message = "Pre Merge pull request !#{pull_request.iid} from "                   "#{pull_request.author.name}/#{pull_request.source_branch}\n"

        repository.merge_to_ref(
          pull_request.author,
          source_sha:      pull_request.diff_refs.head_sha,
          branch:          pull_request.target_branch,
          target_ref:      pull_request.merge_reference_name,
          message:,
          first_parent_ref: nil,
          allow_conflicts:  false
        )
      rescue GitObject::CommandError => ex
        Gitskiff::AppLogger.info(
          service:             self.class.name,
          repo_id:             repo.id,
          path_with_namespace: repo.path_with_namespace,
          iid:                 pull_request.iid,
          diff_refs:           pull_request.diff_refs.as_json,
          message:             ex.message
        )

        # PG lock timeouts and primary Gitaly outages should not count as permanent failures.
        if ex.message.match?(/Please refresh|lock timeout|primary gitaly is not healthy/)
          raise LockError, ex.message
        end

        nil
      end

      # Only run the user-independent validations (no current_user here):
      # push permission and readonly checks belong to the actual resolve flow.
      def check_resolvable
        svc = Repos::PullRequests::Conflicts::BaseService.new(nil, pull_request)
        svc.send(:validate_pr_open!)
        svc.send(:validate_repos_present!)
        svc.send(:validate_branches_exist!)
        svc.send(:validate_resolvable_in_ui!)
        pull_request.mark_as_resolveable!
      end
    end
  end
end
