# frozen_string_literal: true

module Repos
  module PullRequests
    # Merges a pull request via merge, squash, or rebase strategy.
    #
    # Validates permissions, PR state, branch protection, code owner checks,
    # and readonly-item restrictions before calling the Gitaly merge operation.
    #
    # Usage:
    #   result = Repos::PullRequests::MergeService.new(repo, current_user, params).call(pull_request)
    #   result.success?  # => true
    #   result.error?    # => true + result.message for failure reason
    class MergeService < BaseService
      READONLY_ITEMS_DISPLAY_LIMIT = 100

      attr_reader :readonly_items

      def call(pull_request)
        self.pull_request = pull_request
        validate!
        validate_review_requirement!
        pull_request.merge_method = params[:merge_type]
        perform_merge!
        success
      rescue Service::ValidationError => ex
        error(ex.message)
      end

      private

      def validate!
        validate_merge_type_allowed!
        validate_pull_request_state!
        validate_repo_access!
        validate_target_branch!
        validate_conversations_resolved!
        validate_readonly_items!
        validate_code_owner_state!
        validate_required_checks!
      end

      # On the commit that is merged (diff_refs.head_sha), so a push after the
      # gate was evaluated cannot slip in results of another commit
      def validate_required_checks!
        gate = ::PullRequests::CheckGate.new(pull_request, head_sha: pull_request.diff_refs.head_sha).call
        return if gate.passed?

        raise_error I18n.t('repos.pull_requests.errors.required_checks', checks: gate.blocking.map(&:name).join(', '))
      end

      def validate_merge_type_allowed!
        enabled_map = { 'merge' => true, 'squash' => repo.squash_enabled?, 'rebase' => repo.rebase_enabled? }
        if !enabled_map[params[:merge_type]]
          available = enabled_map.select { |_, v| v }.keys.join(' / ')
          raise_error I18n.t('repos.pull_requests.errors.merge_type_disabled',
                              type: params[:merge_type], available:)
        end
      end

      def validate_pull_request_state!
        raise_error I18n.t('repos.pull_requests.errors.merge_draft')          if pull_request.draft?
        raise_error I18n.t('repos.pull_requests.errors.merge_no_permission')  unless can?(current_user, :accept_pr, repo)
        raise_error I18n.t('repos.pull_requests.errors.merge_already_done')   unless pull_request.opened?
        raise_error I18n.t('repos.pull_requests.errors.merge_not_mergeable')  unless pull_request.can_be_merged? || pull_request.unchecked?
        raise_error I18n.t('repos.pull_requests.errors.merge_blocked_prs')    unless pull_request.pr_blocks_merged?
      end

      # Verdicts are taken for the commit this merge takes (the same head the
      # CI gate checks), so a push racing the merge cannot ride on an approval
      # of the previous head
      def validate_review_requirement!
        state = pull_request.refresh_check_state!(head_sha: pull_request.diff_refs.head_sha)
        return if [ PullRequest::NO_NEED_STATE, PullRequest::PASS_STATE ].include?(state)

        raise_error I18n.t('repos.pull_requests.errors.merge_review_pending')
      end

      def validate_repo_access!
        raise_error I18n.t('repos.pull_requests.errors.pr_disabled')       unless can?(current_user, :manage_readonly_pull_request, repo)
        raise_error I18n.t('repos.pull_requests.errors.target_repo_gc')    if repo.git_gc_locked?
      end

      def validate_target_branch!
        branch = repo.fetch_protected_branch_by_name(pull_request.target_branch)
        protection_state = if branch&.protection_source_manual?
                             branch.protection_state
                           else
                             BranchProtectionPolicy.protection_state_for(repo, pull_request.target_branch)
                           end

        if protection_state == 'readonly'
          raise_error I18n.t('repos.pull_requests.errors.target_branch_readonly', branch: pull_request.target_branch)
        elsif protection_state == 'protected'
          policy = BranchProtectionPolicy.resolve_for(repo, pull_request.target_branch)
          raise_error I18n.t('repos.pull_requests.errors.merge_no_permission') unless policy&.user_can_merge?(current_user)
        end
      end

      def validate_conversations_resolved!
        policy = pull_request.current_protection_policy
        return unless policy&.require_all_conversations_resolved?
        return unless pull_request.diff_positions.where(resolved_state: false).exists?
        raise_error I18n.t('repos.pull_requests.errors.unresolved_conversations')
      end

      def validate_readonly_items!
        return unless repo.readonly_enabled?

        readonly = repo.readonly_items_under_branch(pull_request.target_branch)
        return if readonly.blank?

        modified = pull_request.diffs.diff_files.map(&:old_path).first(READONLY_ITEMS_DISPLAY_LIMIT)
        @readonly_items = modified.select { |path| ReadonlyItem.path_readonly?(readonly, path) }
        raise_error I18n.t('repos.pull_requests.errors.readonly_items_modified') if @readonly_items.present?
      end

      def validate_code_owner_state!
        raise_error I18n.t('repos.pull_requests.errors.code_owner_checking') if pull_request.code_owner_checking?
      end

      def perform_merge!
        raise_error I18n.t('repos.pull_requests.errors.merge_not_mergeable') unless pull_request.diff_refs.base_sha

        merge_and_finalize!
      rescue ::PullRequests::MergeIntent::Busy
        raise_error I18n.t('repos.pull_requests.errors.merge_in_progress')
      rescue GitObject::Repository::ConflictError => ex
        pull_request.mark_as_unchecked!
        pull_request.mark_as_unmergeable!
        raise_error ex.message
      rescue GitObject::CommandError, GitObject::Repository::GitError => ex
        msg = ex.message
        msg = I18n.t('repos.pull_requests.errors.squash_conflict') + "\n#{msg}" if squash? && msg.include?('conflicts have not been resolved')
        raise_error msg
      rescue Service::ValidationError
        raise
      rescue StandardError => ex
        Gitskiff::AppLogger.info(
          service:  self.class.name,
          repo:     repo.path_with_namespace,
          iid:      pull_request.iid,
          error:    ex.class.name,
          message:  ex.message
        )
        raise_error I18n.t('repos.pull_requests.errors.merge_not_mergeable')
      end

      # The merge intent is written before the target branch moves. An error of
      # the RPC does not mean the branch stayed (post-receive runs after the
      # update), so the branch itself decides.
      def merge_and_finalize!
        base = target_tip
        raise_error I18n.t('repos.pull_requests.errors.merge_not_mergeable') unless base

        tip = nil
        record = lambda do |sha|
          tip = sha
          ::PullRequests::MergeIntent.record!(pull_request, base:, tip: sha, method: params[:merge_type],
                                                          user_id: current_user.id)
        end

        begin
          execute_merge!(base, &record)
        rescue StandardError
          return if tip && finalize?

          ::PullRequests::MergeIntent.clear!(pull_request, tip:) if tip
          raise_target_moved! if target_tip != base
          raise
        end
        return if finalize?

        ::PullRequests::MergeIntent.clear!(pull_request, tip:)
        raise_target_moved! if target_tip != base
        raise_error I18n.t('repos.pull_requests.errors.merge_not_mergeable')
      end

      def execute_merge!(base, &record)
        if squash?
          repository.squash(current_user, pull_request, commit_message, base:, remote_ip:, &record)
        elsif rebase?
          repository.rebase(current_user, pull_request, base:, remote_ip:, &record)
        else
          repository.merge(current_user, pull_request.diff_refs.head_sha, pull_request, commit_message,
                           base:, remote_ip:, &record)
        end
      end

      def finalize? = ::PullRequests::FinalizeMergeService.new(pull_request).call

      def target_tip
        repository.raw_repository.find_branch(pull_request.target_branch)&.target
      end

      def raise_target_moved!
        raise_error I18n.t('repos.pull_requests.errors.target_branch_moved', branch: pull_request.target_branch)
      end

      def squash?  = params[:merge_type] == 'squash'
      def rebase?  = params[:merge_type] == 'rebase'
      def remote_ip = params[:remote_ip]

      def commit_message
        params[:message].presence ||
          "Merge pull request !#{pull_request.iid} from #{pull_request.repo&.namespace&.path}/#{pull_request.source_branch}\n"
      end
    end
  end
end
