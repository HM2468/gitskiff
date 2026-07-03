module OperateLogs
  module Writers
    class PrWriter < BaseWriter
      AC = OperateLogs::ActionCode

      def self.check_pass(pr, user:, score:)
        new(
          target: pr, user: user,
          action_code: AC::PR_CHECK_PASS,
          after_change_value: score.to_s,
          meta: { 'score' => score, 'reviewer_name' => user&.name }
        ).write
      end

      def self.force_check_pass(pr, user:)
        new(target: pr, user: user, action_code: AC::PR_FORCE_CHECK_PASS).write
      end

      def self.check_over(pr, user:, score:)
        new(
          target: pr, user: user,
          action_code: AC::PR_CHECK_OVER,
          after_change_value: score.to_s,
          meta: { 'score' => score, 'reviewer_name' => user&.name }
        ).write
      end

      def self.push_code(pr, user:, commit_sha: nil, commit_count: nil, force: false, reset_states: [])
        new(
          target: pr, user: user,
          action_code: force ? AC::PR_FORCE_PUSH_CODE : AC::PR_PUSH_CODE,
          meta: { 'commit_sha' => commit_sha, 'commit_count' => commit_count,
                  'reset_states' => reset_states }.compact
        ).write
      end

      def self.merge(pr, user:, method:, commit_sha: nil)
        new(
          target: pr, user: user,
          action_code: AC::PR_MERGE,
          meta: { 'merge_method' => method, 'merge_commit_sha' => commit_sha }.compact
        ).write
      end

      def self.close(pr, user:)
        new(target: pr, user: user, action_code: AC::PR_CLOSE).write
      end

      def self.reopen(pr, user:, reset_states: [])
        new(
          target: pr, user: user,
          action_code: AC::PR_REOPEN,
          meta: { 'reset_states' => reset_states }.presence
        ).write
      end

      def self.change_title(pr, user:, before:, after:)
        new(
          target: pr, user: user,
          action_code: AC::PR_CHANGE_TITLE,
          before_change_value: before,
          after_change_value: after
        ).write
      end

      def self.change_body(pr, user:, before:, after:)
        new(
          target: pr, user: user,
          action_code: AC::PR_CHANGE_BODY,
          before_change_value: before,
          after_change_value: after
        ).write
      end

      def self.change_target_branch(pr, user:, before_branch:, after_branch:, reset_states: [])
        new(
          target: pr, user: user,
          action_code: AC::PR_CHANGE_TARGET_BRANCH,
          meta: { 'before_branch' => before_branch, 'after_branch' => after_branch,
                  'reset_states' => reset_states }.compact
        ).write
      end

      def self.change_draft(pr, user:, to_draft:)
        code = to_draft ? AC::PR_CHANGE_DRAFT : AC::PR_CANCEL_DRAFT
        new(target: pr, user: user, action_code: code).write
      end

      def self.set_assignee(pr, user:, assignee:, score:)
        new(
          target: pr, user: user,
          action_code: AC::PR_SET_ASSIGNEE,
          after_change_id: assignee&.id,
          after_change_value: score.to_s,
          meta: { 'reviewer_name' => assignee&.name, 'score' => score }
        ).write
      end

      def self.unset_assignee(pr, user:, assignee:, score:)
        new(
          target: pr, user: user,
          action_code: AC::PR_UNSET_ASSIGNEE,
          after_change_id: assignee&.id,
          after_change_value: score.to_s,
          meta: { 'reviewer_name' => assignee&.name, 'score' => score }
        ).write
      end

      def self.unset_assignees_bulk(pr, user:, assignees_with_score)
        rows = assignees_with_score.map do |assignee, score|
          {
            target_id:         pr.id,
            target_type:       'PullRequest',
            user_id:           user&.id,
            state_type:        AC::PR_UNSET_ASSIGNEE,
            after_change_id:   assignee.id,
            after_change_value: score.to_s,
            metadata:          { 'reviewer_name' => assignee.name, 'score' => score },
            created_at:        Time.current,
            updated_at:        Time.current
          }
        end
        bulk_write(rows)
      end

      def self.reset_assign_result(pr, user:, assignee:)
        new(
          target: pr, user: user,
          action_code: AC::PR_RESET_ASSIGN_RESULT,
          after_change_id: assignee&.id,
          meta: { 'reviewer_name' => assignee&.name }
        ).write
      end

      def self.set_codeowner(pr, user:, assignee:, score:, with_assign: false)
        code = with_assign ? AC::PR_SET_CODEOWNER_WITH_ASSIGN : AC::PR_SET_CODEOWNER
        new(
          target: pr, user: user,
          action_code: code,
          after_change_id: assignee&.id,
          after_change_value: score.to_s,
          meta: { 'reviewer_name' => assignee&.name, 'score' => score }
        ).write
      end

      def self.unset_codeowner(pr, user:, assignee:)
        new(
          target: pr, user: user,
          action_code: AC::PR_UNSET_CODEOWNER,
          after_change_id: assignee&.id,
          meta: { 'reviewer_name' => assignee&.name }
        ).write
      end

      def self.review_recheck(pr, user:, target_user:, note_id:)
        new(
          target: pr, user: user,
          action_code: AC::PR_REVIEW_RECHECK,
          after_change_id: target_user&.id,
          meta: { 'note_id' => note_id, 'reviewer_name' => target_user&.name }
        ).write
      end

      def self.add_block(pr, user:, ref_pr:)
        new(
          target: pr, user: user,
          action_code: AC::PR_ADD_BLOCK_PR,
          after_change_id: ref_pr.id,
          after_change_value: ref_pr.iid.to_s,
          meta: { 'ref_pr_iid' => ref_pr.iid, 'ref_pr_title' => ref_pr.title }
        ).write
      end

      def self.remove_block(pr, user:, ref_pr:)
        new(
          target: pr, user: user,
          action_code: AC::PR_REMOVE_BLOCK_PR,
          after_change_id: ref_pr.id,
          after_change_value: ref_pr.iid.to_s,
          meta: { 'ref_pr_iid' => ref_pr.iid, 'ref_pr_title' => ref_pr.title }
        ).write
      end

      def self.add_label(pr, user:, label:)
        new(
          target: pr, user: user,
          action_code: AC::PR_ADD_LABEL,
          after_change_id: label.id,
          after_change_value: label.name
        ).write
      end

      def self.remove_label(pr, user:, label:)
        new(
          target: pr, user: user,
          action_code: AC::PR_REMOVE_LABEL,
          after_change_id: label.id,
          after_change_value: label.name
        ).write
      end

      def self.link_ticket(pr, user:, ticket:)
        new(
          target: pr, user: user,
          action_code: AC::PR_LINK_TICKET,
          after_change_id: ticket.id,
          after_change_value: ticket.ident
        ).write
      end

      def self.unlink_ticket(pr, user:, ticket:)
        new(
          target: pr, user: user,
          action_code: AC::PR_UNLINK_TICKET,
          after_change_id: ticket.id,
          after_change_value: ticket.ident
        ).write
      end

      def self.change_priority(pr, user:, before_id:, after_id:)
        code = before_id.to_i == 0 ? AC::TICKET_SET_PRIORITY : AC::TICKET_CHANGE_PRIORITY
        new(
          target: pr, user: user,
          action_code: code,
          before_change_value: before_id.to_s,
          after_change_value: after_id.to_s
        ).write
      end

      private

      def build_columns
        {
          change_type:         payload[:change_type],
          before_change_id:    payload[:before_change_id],
          before_change_value: payload[:before_change_value].to_s.presence,
          after_change_id:     payload[:after_change_id],
          after_change_value:  payload[:after_change_value].to_s.presence,
          through_id:          payload[:through]&.id,
          through_type:        payload[:through]&.class&.name,
          metadata:            payload[:meta]
        }.compact
      end
    end
  end
end
