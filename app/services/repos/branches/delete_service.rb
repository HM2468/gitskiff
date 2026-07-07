# frozen_string_literal: true

module Repos
  module Branches
    # Deletes a git branch (lightweight, no cascade).
    #
    # Refuses to delete the default branch or any protected branch.
    # Does NOT close related pull requests — use DestroyService for full teardown.
    #
    # Usage:
    #   result = Repos::Branches::DeleteService.new(repo, current_user, branch_name: 'fix/typo').call
    #   result.success?  # => true / false
    class DeleteService < Service::RepoBase
      include Validatable

      authorize :push_code, on: -> { repo }
      validate  :not_default_branch?
      validate  :branch_exists?
      validate  :not_protected?

      def initialize(repo, current_user, branch_name:)
        super(repo, current_user)
        @branch_name = branch_name
      end

      def call
        ServiceResponse.wrap do
          validate!
          repository.rm_branch(@branch_name, current_user)
          Event.create_ref_event(repo, current_user, @branch, 'delete')
          Branch.where(repo_id: repo.id, name: @branch_name).update_all(deleted_at: Time.current)
          success
        end
      end

      private

      def not_default_branch?
        if @branch_name == repo.default_branch
          raise Service::ForbiddenStateError, I18n.t('repos.branches.errors.cannot_delete_default')
        end
      end

      def branch_exists?
        @branch = repository.find_branch(@branch_name)
        raise Service::NotFoundError, I18n.t('repos.branches.errors.not_found') unless @branch
      end

      def not_protected?
        if repo.effective_branch_protection_state(@branch_name) != 'none'
          raise Service::ForbiddenStateError, I18n.t('repos.branches.errors.cannot_delete_protected')
        end
      end
    end
  end
end
