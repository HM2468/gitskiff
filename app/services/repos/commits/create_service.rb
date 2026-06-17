# frozen_string_literal: true

module Repos
  module Commits
    # Base service for operations that write a new commit to the repository.
    #
    # Subclasses implement #create_commit! to perform the actual Gitaly write.
    # This class handles shared validation and the standard call → validate → commit flow.
    #
    # Recognised params keys:
    #   :branch_name      — target branch for the commit
    #   :start_repo       — repository to branch from (defaults to @repo)
    #   :start_branch     — branch in start_repo to branch from (defaults to branch_name)
    #   :force            — skip the "branch already exists" check
    class CreateService < Service::RepoBase
      # Raised by subclasses via #raise_validation_error for expected validation failures.
      ValidationError = Class.new(Service::ValidationError)
      # Raised by #commit_change when the Gitaly operation fails in an expected way.
      ChangeError     = Class.new(Service::Error)

      def initialize(*args)
        super

        @branch_name  = params[:branch_name]
        @start_repo   = params[:start_repo]  || @repo
        @start_branch = params[:start_branch] || @branch_name
        @force        = params[:force] || false
      end

      def call
        validate!
        success(payload: { result: create_commit! })
      rescue ValidationError, ChangeError,
             Gitskiff::Git::Index::IndexError,
             Gitskiff::Git::CommitError,
             Repos::PushConfigs::Errors::BaseError => ex
        error(ex.message)
      rescue => ex
        Gitskiff::AppLogger.info(
          service:  self.class.name,
          repo_id:  repo.id,
          params:   params.except(:file_content, :commit_message),
          error:    ex.class.name,
          message:  ex.message
        )
        error(I18n.t('repos.commits.errors.update_failed'))
      end

      private

      # Subclasses must implement this and return the commit object.
      def create_commit!
        raise NotImplementedError, "#{self.class}#create_commit! is not implemented"
      end

      # Convenience wrapper so subclasses can raise ValidationError with a message.
      def raise_validation_error(message)
        raise ValidationError, message
      end

      def cross_branch?
        @start_branch != @branch_name || @start_repo != @repo
      end

      def force?
        !!@force
      end

      def validate!
        validate_permissions!
        validate_on_branch!
        validate_branch_existence!
        validate_new_branch_name! if cross_branch?
      end

      def validate_permissions!
        raise_validation_error I18n.t('repos.commits.errors.no_push_permission') unless pushable?
      end

      def pushable?
        pb = repo.fetch_protected_branch_by_name(@branch_name)

        if pb&.branch_type_protected?
          return false unless pb.really_protected_allow_push?(current_user)
        end
        return false if pb&.branch_type_readonly?

        repo.match_branch_rule?(current_user, @branch_name) && can?(current_user, :push_code, repo)
      end

      def validate_on_branch!
        if !@start_repo.empty_repo? && !@start_repo.repository.branch_exists?(@start_branch)
          raise_validation_error I18n.t('repos.commits.errors.not_on_branch')
        end
      end

      def validate_branch_existence!
        if !repo.empty_repo? && cross_branch? && repository.branch_exists?(@branch_name) && !force?
          raise_validation_error I18n.t('repos.commits.errors.branch_already_exists', branch: @branch_name)
        end
      end

      def validate_new_branch_name!
        unless Gitskiff::GitRefValidator.validate(@branch_name)
          raise_validation_error I18n.t('repos.branches.errors.name_invalid')
        end
      end
    end
  end
end
