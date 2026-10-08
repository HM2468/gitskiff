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
      # Raised by subclasses via #raise_validation_error for expected validation
      # failures; http_status tells API callers what kind of failure it was.
      class ValidationError < Service::ValidationError
        def initialize(message = nil, http_status: 422)
          super(message)
          @http_status = http_status
        end
      end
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
      rescue ValidationError => ex
        error(ex.message, http_status: ex.http_status)
      rescue ChangeError,
             GitObject::Index::IndexError,
             GitObject::CommitError,
             GitObject::PreReceiveError,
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
      def raise_validation_error(message, http_status: 422)
        raise ValidationError.new(message, http_status:)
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
        raise_validation_error I18n.t('repos.commits.errors.no_push_permission'), http_status: 403 unless pushable?
      end

      def pushable?
        repo.allow_push?(current_user, @branch_name)
      end

      def validate_on_branch!
        if !@start_repo.empty_repo? && !@start_repo.repository.branch_exists?(@start_branch)
          raise_validation_error I18n.t('repos.commits.errors.not_on_branch'), http_status: 404
        end
      end

      def validate_branch_existence!
        if !repo.empty_repo? && cross_branch? && repository.branch_exists?(@branch_name) && !force?
          raise_validation_error I18n.t('repos.commits.errors.branch_already_exists', branch: @branch_name), http_status: 409
        end
      end

      def validate_new_branch_name!
        unless GitObject::RefValidator.validate(@branch_name)
          raise_validation_error I18n.t('repos.branches.errors.name_invalid')
        end
      end
    end
  end
end
