# frozen_string_literal: true

module Repos
  module Filex
    # Commits multiple file actions (create/update/move/delete/chmod) in one transaction.
    #
    # Used by the suggestion-apply flow and the web IDE to batch file changes.
    #
    # Usage:
    #   Repos::Filex::MultiService.new(repo, current_user, params).call
    class MultiService < Service::RepoBase
      # Actions that require an existing file and can become stale.
      MUTABLE_ACTIONS = %w[update move delete chmod].freeze
      # All supported action types.
      VALID_ACTIONS   = %w[create update move delete chmod].freeze

      private

      def create_commit!
        actions = mark_infer_content(params[:actions])
        commit_actions!(actions, validate_push_config: params[:validate_push_config])
      end

      # When content is nil on a move action, Gitaly infers it from the source file.
      # `content: ''` explicitly sets the file to empty.
      def mark_infer_content(actions)
        actions.map { |a| a[:content].nil? ? a.merge(infer_content: true) : a }
      end

      def commit_actions!(actions, validate_push_config: false)
        repository.multi_action(
          current_user,
          message:              @commit_message,
          ref_name:             Gitskiff::Git::BRANCH_REF_PREFIX + @branch_name,
          actions:,
          author_email:         @author_email,
          author_name:          @author_name,
          start_repo:           @start_repo,
          start_branch_name:    @start_branch,
          force:                force?,
          validate_push_config:,
          remote_ip:            params[:remote_ip]
        )
      rescue ArgumentError => ex
        raise_validation_error(ex.message)
      end

      def validate!
        super
        params[:actions].each do |action|
          validate_action_type!(action)
          validate_not_readonly!(action)
          validate_not_stale!(action)
        end
      end

      def validate_action_type!(action)
        return if VALID_ACTIONS.include?(action[:action].to_s)
        raise_validation_error I18n.t('repos.filex.errors.unsupported_action', action: action[:action])
      end

      def validate_not_readonly!(action)
        if readonly?(action[:file_path], action[:previous_path])
          raise_validation_error I18n.t('repos.filex.errors.readonly_path', path: action[:file_path])
        end
      end

      def validate_not_stale!(action)
        return unless MUTABLE_ACTIONS.include?(action[:action].to_s)

        path = action[:previous_path] || action[:file_path]
        raise_validation_error I18n.t('repos.filex.errors.stale_content')           if stale?(path, action[:last_commit_id])
      end
    end
  end
end
