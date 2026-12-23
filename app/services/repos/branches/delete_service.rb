# frozen_string_literal: true

module Repos
  module Branches
    # Deletes a branch from the Branches page or the API.
    #
    # Refuses the default branch and any protected or read-only branch, then
    # removes the ref, marks the branch rows gone and closes the open pull
    # requests that hang on the branch (source or target).
    #
    # Closing them is what every branch deletion does — a push that removes
    # the ref (Git::PushService#cleanup_deleted_branches) and the merge box's
    # delete-source-branch (DestroyService) do the same — so a pull request
    # is never left open on a branch that no longer exists. What DestroyService
    # does on top is its own: it is the teardown after a merge, which goes
    # through a protected source branch the user may push (and resets that
    # protection) and may move the default branch; both are refused here, so
    # this service has no protection to reset and no default branch to move.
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
          Branch.where(repo_id: repo.id, name: @branch_name).update_all(deleted_at: Time.current)
          close_pull_requests
          clean_readonly_items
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

      # Best-effort like DestroyService: the ref is gone by now, so a failed
      # close is logged, not raised — such a pull request is closed by its
      # next diff reload (Repos::PullRequests::ReloadDiffsService#close_if_branch_gone)
      def close_pull_requests
        PullRequest.close_with_branch_and_repo_id(@branch_name, repo.id, current_user)
      rescue => ex
        Gitskiff::AppLogger.warn("#{self.class.name}#close_pull_requests failed: #{ex.message}")
      end

      def clean_readonly_items
        repo.clean_readonly_items_under_branch(@branch_name) if repo.readonly_enabled?
      end
    end
  end
end
