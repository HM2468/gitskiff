# frozen_string_literal: true

module Repos
  module Files
    # Base class for repository file-read services (blob, tree).
    #
    # Validates read access, non-empty repo, and no in-progress GC
    # before the subclass performs its specific query.
    class BaseService < Service::RepoBase
      def initialize(repo, current_user, options = {})
        super(repo, current_user, options)
      end

      protected

      def validate!
        validate_read_access!
        validate_repo_not_empty!
        validate_no_git_gc!
      end

      def validate_read_access!
        unless can?(current_user, :read_repo, repo) && can?(current_user, :download_code, repo)
          raise Service::AuthorizationError, I18n.t('repos.files.errors.no_access')
        end
      end

      def validate_repo_not_empty!
        raise Service::ValidationError, I18n.t('repos.files.errors.empty_repo') if repo.empty_repo?
      end

      def validate_no_git_gc!
        raise Service::ForbiddenStateError, I18n.t('repos.files.errors.gc_in_progress') if repo.git_gc_locked?
      end
    end
  end
end
