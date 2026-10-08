# frozen_string_literal: true

module Repos
  module Filex
    # Base class for Gitaly file-mutation services (create, update, delete, move).
    #
    # Extends Repos::Commits::CreateService with file-specific helpers:
    # author info extraction, readonly-path checking, and stale-commit detection.
    # Shared by the Web editor / uploads and the API (POST .../commits), so both
    # enforce the same branch protection, read-only paths and push rules.
    class BaseService < Repos::Commits::CreateService
      def initialize(*args)
        super

        git_user = GitObject::User.from_gitskiff(current_user)

        @author_email    = params[:author_email]    || git_user.email
        @author_name     = params[:author_name]     || git_user.name
        @commit_message  = params[:commit_message]
        @last_commit_sha = params[:last_commit_sha]
        @file_path       = params[:file_path]
        @previous_path   = params[:previous_path]
        @file_content    = params[:file_content]
        @file_content    = Base64.decode64(@file_content) if params[:file_content_encoding] == 'base64'
      end

      # Returns true if the file at path has a different last-commit SHA than expected.
      # Used to detect concurrent edits before writing.
      def stale?(path, expected_sha)
        return false if expected_sha.blank?

        last = @start_repo.repository.last_commit_for_path(@start_branch, path)
        last.sha != expected_sha
      end

      # Returns true if the file or directory is marked read-only on the current branch.
      def readonly?(file_path, previous_path = nil)
        repo.path_readonly?(@branch_name, file_path) ||
          (previous_path.present? && previous_path != file_path &&
           repo.path_readonly?(@branch_name, previous_path))
      end

      # Web / API commits skip the git update hook's push-rule checks (it only
      # runs for git client pushes), so the repo push rules are checked here
      def validate_push_config? = true

      def raise_readonly_error(path)
        raise_validation_error I18n.t('repos.filex.errors.readonly_path', path:), http_status: 403
      end

      def raise_stale_error
        raise_validation_error I18n.t('repos.filex.errors.stale_content'), http_status: 409
      end

      def validate_file_path!
        raise_validation_error I18n.t('repos.filex.errors.empty_file_path') if @file_path.blank?
      end

      private

      def validate!
        raise_validation_error I18n.t('repos.files.errors.online_edit_disabled'), http_status: 403 unless repo.web_edit_enabled
        raise_validation_error I18n.t('repos.files.errors.gc_in_progress')       if repo.git_gc_locked?
        super
      end
    end
  end
end
