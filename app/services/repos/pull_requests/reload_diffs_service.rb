# frozen_string_literal: true

module Repos
  module PullRequests
    # Reloads the diff data for an open pull request after a branch push.
    #
    # Responsibilities:
    #   - Closes the PR if the source branch or target branch is gone
    #   - Syncs commit-to-ticket links for newly added commits
    #   - Updates diff positions after a force push
    #   - Creates an operation log entry
    #   - Triggers re-check / re-test / reload assign status when review=true
    #   - Fires the merge_request_hooks webhook
    #
    # Usage:
    #   Repos::PullRequests::ReloadDiffsService.new(pull_request, pusher_id).call(
    #     log:           true,
    #     review:        true,
    #     is_force_push: false,
    #     branch_type:   'source_branch_changed'
    #   )
    class ReloadDiffsService
      def initialize(pull_request, current_user_id)
        @pull_request    = pull_request
        @current_user_id = current_user_id
      end

      def call(log: true, review: true, is_force_push: false, branch_type: 'source_branch_changed')
        @pull_request.reload

        return unless @pull_request.opened?
        return close_if_branch_gone unless branches_exist?

        sync_ticket_links
        sync_diff_positions
        update_updater
        write_operation_log(log:, is_force_push:, branch_type:)
        trigger_review_actions if review
        fire_webhook(branch_type)
      end

      private

      def branches_exist?
        @pull_request.target_branch_exists?
      end

      def close_if_branch_gone
        Gitskiff::AppLogger.info(
          "#{self.class.name}: closing PR #{@pull_request.repo.path_with_namespace}##{@pull_request.iid} — branch gone"
        )
        @pull_request.update(state_event: 'close')
      end

      def sync_ticket_links
        old_msgs = @pull_request.st_commits.to_a.map { |c| c[:message] }
        @pull_request.reload_code
        new_msgs = @pull_request.st_commits.to_a.map { |c| c[:message] }
        new_msgs = new_msgs - old_msgs
        return if new_msgs.blank?

        ids = @pull_request.commit_link_ticket_ids(new_msgs)
        ids.uniq.each { |id| @pull_request.add_relate_ticket_by_id(id) }
      rescue => ex
        Rails.logger.error("#{self.class}#sync_ticket_links: #{ex.message}")
      end

      def sync_diff_positions
        @pull_request.diff_positions.each do |dp|
          dp.update_position
          dp.save if dp.changed?
        end
      end

      def update_updater
        return if @current_user_id == @pull_request.updated_by_id

        @pull_request.update(updated_by_id: @current_user_id)
      end

      # The reopen event itself is logged synchronously by
      # PullRequestCallbacks#track_attribute_changes (see that method for
      # why) — this job only re-syncs diffs/ticket links after the branch
      # comes back, so a 'reopen' branch_type logs as a plain push rather
      # than a second PR_REOPEN entry.
      def write_operation_log(log:, is_force_push:, branch_type:)
        return unless log

        action = if is_force_push
                   OperateLog::FORCE_PUSH
                 elsif branch_type == OperateLog::CHANGE_TARGET_BRANCH_STR
                   branch_type
                 else
                   OperateLog::PUSH
                 end
        @pull_request.create_operation_log(action)
      end

      # New commits invalidate standing approvals: an "approved" verdict was
      # given against a specific diff, so once that diff changes the approval
      # no longer speaks to the new code. Request-changes/abstain verdicts are
      # untouched — those still require the reviewer to re-vote or an admin to
      # dismiss.
      def trigger_review_actions
        reset_stale_approvals
      end

      def reset_stale_approvals
        approved_reviewers = @pull_request.pr_reviewers.reviewers.where(result: 'approved')
        return @pull_request.refresh_check_state! if approved_reviewers.blank?

        was_approved = @pull_request.check_approved?
        approved_reviewers.update_all(result: 'pending')

        if was_approved
          # re_check (no bang) only flips the in-memory state; re_check! persists it.
          @pull_request.re_check! if @pull_request.may_re_check?
        else
          @pull_request.refresh_check_state!
        end
      end

      def fire_webhook(branch_type)
        action_desc = branch_type == OperateLog::CHANGE_TARGET_BRANCH_STR ? 'target_branch_changed' : branch_type
        EventBus.publish('pull_request.push_code', actor: @pull_request.updated_by, subject: @pull_request, team: @pull_request.team,
                                                  metadata: { head_sha: @pull_request.head_sha })
      end
    end
  end
end
