# frozen_string_literal: true

module Repos
  module Branches
    # Full branch teardown: removes the git ref and cascades to related records.
    #
    # Cascade effects (all best-effort, logged on failure):
    #   - Resets the branch protection to 'none'
    #   - Soft-deletes the Branch database row
    #   - Closes open pull requests targeting this branch
    #   - Clears readonly items under the branch
    #   - Cleans branch–ticket refs
    #   - Updates the repo's default branch if needed
    #   - Fires a ref-removal event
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
          fire_event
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

      def fire_event
        if @ref_pr_id
          Event.create_ref_event(repo, current_user, @branch, 'rm', 'refs/heads', @ref_pr_id)
        else
          Event.create_ref_event(repo, current_user, @branch, 'rm')
        end
      end

      def cascade_cleanup
        close_pull_requests
        clean_readonly_items
        repo.clean_branch_ticket_refs(@branch_name)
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
