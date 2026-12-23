# frozen_string_literal: true

module Repos
  module Branches
    # Tears a branch down after a merge — the merge box's delete-source-branch.
    #
    # Removes the git ref and cascades to the records hanging on the branch:
    #   - Resets the branch protection to 'none' (a protected source branch
    #     may go when the user may push it; a read-only one is refused)
    #   - Soft-deletes the Branch database row
    #   - Closes the open pull requests that have the branch as source or
    #     target — what every branch deletion does, the Branches page and
    #     the API through DeleteService included
    #   - Clears readonly items under the branch
    #   - Updates the repo's default branch when the branch was it
    #
    # The row and the pull requests are best-effort and logged on failure: the
    # ref is gone by then. What sets this service apart from DeleteService is
    # the protection reset and the default branch move; see there.
    #
    # Usage:
    #   result = Repos::Branches::DestroyService.new(
    #     repo, current_user,
    #     branch_name:    'fix/old-feature',
    #     skip_db_record: false,
    #     ref_pr_id:      42
    #   ).call
    #   result.success?  # => true / false
    class DestroyService < Service::RepoBase
      include Validatable

      validate :not_default_branch?
      validate :branch_exists?

      def initialize(repo, current_user, branch_name:, skip_db_record: false, ref_pr_id: nil)
        super(repo, current_user)
        @branch_name    = branch_name
        @skip_db_record = skip_db_record
        @ref_pr_id      = ref_pr_id
      end

      def call
        ServiceResponse.wrap do
          validate!
          remove_protection
          repository.rm_branch(@branch_name, current_user)
          record_deletion unless @skip_db_record
          update_default_branch_if_needed
          cascade_cleanup
          success
        end
      end

      private

      def remove_protection
        protection_state = repo.effective_branch_protection_state(@branch_name)
        return if protection_state == 'none'

        if protection_state == 'readonly'
          raise Service::ForbiddenStateError, I18n.t('repos.branches.errors.cannot_delete_readonly')
        end

        if protection_state == 'protected' && !repo.allow_push?(current_user, @branch_name)
          raise Service::AuthorizationError, I18n.t('repos.branches.errors.cannot_delete_protected_no_permission')
        end

        repo.fetch_protected_branch_by_name(@branch_name)&.set_to_normal
      end

      def record_deletion
        Branch.delete!(repo, @branch_name)
      rescue => ex
        Gitskiff::AppLogger.warn("#{self.class.name}#record_deletion failed: #{ex.message}")
      end

      def update_default_branch_if_needed
        repo.update_default_branch if repo.stored_default_branch == @branch_name
      end

      def cascade_cleanup
        close_pull_requests
        clean_readonly_items
      end

      def close_pull_requests
        PullRequest.close_with_branch_and_repo_id(@branch_name, repo.id, current_user)
      rescue => ex
        Gitskiff::AppLogger.warn("#{self.class.name}#close_pull_requests failed: #{ex.message}")
      end

      def clean_readonly_items
        repo.clean_readonly_items_under_branch(@branch_name) if repo.readonly_enabled?
      end

      # ---------- validation ----------

      def not_default_branch?
        if @branch_name == repo.repository.default_branch
          raise Service::ForbiddenStateError, I18n.t('repos.branches.errors.cannot_delete_default')
        end
      end

      def branch_exists?
        @branch = repository.find_branch(@branch_name)
        raise Service::NotFoundError, I18n.t('repos.branches.errors.not_found') unless @branch
      end
    end
  end
end
