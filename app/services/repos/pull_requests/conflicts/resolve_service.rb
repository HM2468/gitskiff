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

          pull_request.mark_as_resolving
          PullRequest::ManageJob.perform_later(:resolve_conflicts, pull_request.id,
                                           user_id: current_user.id, parameters: options)
          { pull_request_url: repo_pull_request_url(
            target_repo.namespace.path, target_repo.path, pull_request.iid
          ) }
        end

        # Called by the worker to execute the actual git resolution.
        def resolve_conflicts
          update = conflicts.resolver.resolve_conflicts(
            target_repo.repository,
            resolution,
            source_branch: pull_request.source_branch,
            target_branch: pull_request.target_branch
          )

          Git::PostReceiveJob.perform_later(
            target_repo.path_with_namespace,
            update.oldrev, update.newrev, update.ref_name,
            "user-#{current_user.id}",
            options[:ip],
            'web_push',
            nil
          )
        rescue => ex
          pull_request.mark_as_resolved_timeout
          Gitskiff::AppLogger.error("#{self.class.name}#resolve_conflicts: #{ex.class}: #{ex.message}")
        end

        protected

        def validate!
          validate_not_stale!
          super
          validate_entries_cover_all_conflicts!
        end

        private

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
