# frozen_string_literal: true

module PullRequests
  module Conflicts
    class ResolveService < ::PullRequests::Conflicts::BaseService
      def call
        super

        pull_request.mark_as_resolving

        PullRequestWorker2.perform_async(:resolve_conflicts, pull_request.id, user_id: current_user.id, parameters: options)

        { pull_request_url: format_repo_pull_request_url }
      end

      def format_repo_pull_request_url
        repo_pull_request_url(target_repo, pull_request)
      end

      def resolve_conflicts
        branch_update = conflicts.resolver.resolve_conflicts(
          source_repo.repository,
          resolution,
          source_branch: pull_request.source_branch,
          target_branch: pull_request.target_branch
        )

        PostReceive.perform_async(
          source_repo.path_with_namespace,
          branch_update.oldrev,
          branch_update.newrev,
          branch_update.ref_name,
          "user-#{current_user.id}",
          options[:ip],
          AccessLog::HTTP_PUSH,
          nil)
      rescue => ex
        pull_request.mark_as_resolved_timeout
        Gitskiff::AppLogger.error("#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}")
      end

      protected

      def validate!
        stale_validate!
        super
        entries_validate!
      end

      def stale_validate!
        raise_error t('pull_request.conflict.stale_list') if diff_refs.head_sha != options[:lastest_sha]
      end

      def size_validate!
        raise_error t('pull_request.conflict.non_reslove') if options.to_s.bytesize > (1.5).megabytes
      end

      def entries_validate!
        conflicts_paths = conflicts.files.map { |file| encode!(file.our_path) }
        entries_paths   = options[:entries].map { |e| encode!(e[:file_path]) }

        raise_error t('pull_request.conflict.still_conflict') if (conflicts_paths - entries_paths).present?
        raise_error t('pull_request.conflict.forbidden_handle') if (entries_paths - conflicts_paths).present?
      end

      def commit_message
        options[:message].presence || default_message
      end

      def default_message
        @default_message ||= "Merge branch '#{target_branch}' of #{Gitskiff.config.gitskiff.host}:#{target_repo.path_with_namespace} into #{source_branch}"
      end

      def resolution
        files = options[:entries].map do |entry|
          path = encode_binary(entry[:file_path]) rescue entry[:file_path]
          {
            old_path: path,
            new_path: path,
            content:  entry[:content]
          }
        end
        Gitskiff::Git::Conflict::Resolution.new(current_user, files, commit_message)
      end
    end
  end
end
