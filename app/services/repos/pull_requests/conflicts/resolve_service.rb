# frozen_string_literal: true

module Repos
  module PullRequests
    module Conflicts
      # Enqueues the conflict resolution job and returns the PR URL.
      #
      # The actual resolution runs in PullRequestWorker2 to avoid blocking the
      # web request on a potentially slow Gitaly operation.
      #
      # Usage:
      #   result = Repos::PullRequests::Conflicts::ResolveService.new(
      #     user, pr, lastest_sha: sha, entries: [...], ip: request.ip
      #   ).call
      class ResolveService < BaseService
        def call
          super

          pull_request.mark_as_resolving!
          PullRequest::ManageJob.perform_later(:resolve_conflicts, pull_request.id,
                                           user_id: current_user.id, parameters: options)
          { pull_request_url: repo_pull_request_url(
            target_repo.namespace.path, target_repo.path, pull_request.iid
          ) }
        end

        # Called by the worker to execute the actual git resolution.
        def resolve_conflicts
          conflicts.resolver.resolve_conflicts(
            target_repo.repository,
            resolution,
            source_branch: pull_request.source_branch,
            target_branch: pull_request.target_branch
          )
          reload_after_resolution
        rescue => ex
          # The conflicts are still there: back to unchecked, which the next
          # read (the page or the API) checks again
          pull_request.mark_as_unchecked!
          Gitskiff::AppLogger.error("#{self.class.name}#resolve_conflicts: #{ex.class}: #{ex.message}")
        end

        protected

        def validate!
          validate_not_stale!
          super
          validate_entries_cover_all_conflicts!
        end

        private

        # Gitaly moves the source branch without running its hooks, so the pull
        # request is refreshed here the way a push to the source branch would
        # refresh it: its head ref first (diffs and the check read it), then the
        # diffs, the mergeability check (resolving → unchecked → the verdict),
        # ticket links, the activity and the webhook
        def reload_after_resolution
          pull_request.fetch_ref!
          return pull_request.reload_code unless current_user

          Repos::PullRequests::ReloadDiffsService.new(pull_request, current_user.id).call
        end

        def validate_not_stale!
          raise_error t('pull_request.conflict.stale_list') if diff_refs.head_sha != options[:lastest_sha]
        end

        def validate_entries_cover_all_conflicts!
          conflict_paths = conflicts.files.map { |f| encode!(f.our_path) }
          entry_paths    = options[:entries].map { |e| encode!(e[:file_path]) }

          raise_error t('pull_request.conflict.still_conflict')    if (conflict_paths - entry_paths).present?
          raise_error t('pull_request.conflict.forbidden_handle')  if (entry_paths - conflict_paths).present?
        end

        def resolution
          files = options[:entries].map do |e|
            path = encode_binary(e[:file_path]) rescue e[:file_path]
            { old_path: path, new_path: path, content: e[:content] }
          end
          GitObject::Conflict::Resolution.new(current_user, files, commit_message)
        end

        def commit_message
          options[:message].presence || default_commit_message
        end

        def default_commit_message
          "Merge branch '#{target_branch}' of #{Gitskiff.config.gitskiff.host}:#{target_repo.path_with_namespace} into #{source_branch}"
        end
      end
    end
  end
end
