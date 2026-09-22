module OperateLogs
  module Writers
    class PrWriter < BaseWriter
      private

      def build_columns
        cols = {
          change_type:         payload[:change_type],
          before_change_id:    payload[:before_change_id] || extract_id(payload[:before]),
          before_change_value: string_or_nil(payload[:before_change_value]) || extract_snapshot(payload[:before]),
          after_change_id:     payload[:after_change_id]  || extract_id(payload[:after]),
          after_change_value:  string_or_nil(payload[:after_change_value])  || extract_snapshot(payload[:after]),
          through_id:          payload[:through]&.id,
          through_type:        payload[:through]&.class&.name,
          metadata:            payload[:meta]
        }.compact

        # Populate metadata from well-known payload keys when :meta not explicitly given.
        cols[:metadata] ||= build_metadata
        cols.delete(:metadata) if cols[:metadata].blank?
        cols
      end

      def build_metadata
        meta = {}

        case action_code
        when AC::PR_CHECK_PASS, AC::PR_FORCE_CHECK_PASS, AC::PR_CHECK_OVER
          meta['score']         = payload[:score]          if payload.key?(:score)
          meta['reviewer_name'] = payload[:reviewer_name]  if payload.key?(:reviewer_name)
        when AC::PR_PUSH_CODE, AC::PR_FORCE_PUSH_CODE
          meta['commit_sha']   = payload[:commit_sha]    if payload.key?(:commit_sha)
          meta['commit_count'] = payload[:commit_count]  if payload.key?(:commit_count)
          meta['reset_states'] = payload[:reset_states]  if payload[:reset_states].present?
        when AC::PR_MERGE
          meta['merge_method']    = payload[:merge_method]    if payload.key?(:merge_method)
          meta['merge_commit_sha'] = payload[:merge_commit_sha] if payload.key?(:merge_commit_sha)
        when AC::PR_REOPEN
          meta['reset_states'] = payload[:reset_states] if payload[:reset_states].present?
        when AC::PR_CHANGE_TARGET_BRANCH
          meta['before_branch'] = payload[:before_branch] if payload.key?(:before_branch)
          meta['after_branch']  = payload[:after_branch]  if payload.key?(:after_branch)
          meta['reset_states']  = payload[:reset_states]  if payload[:reset_states].present?
        when AC::PR_ADD_BLOCK_PR, AC::PR_REMOVE_BLOCK_PR
          meta['ref_pr_iid']   = payload[:ref_pr_iid]   if payload.key?(:ref_pr_iid)
          meta['ref_pr_title'] = payload[:ref_pr_title] if payload.key?(:ref_pr_title)
        when AC::PR_SET_REVIEWER, AC::PR_UNSET_REVIEWER, AC::PR_DISMISS_REVIEW,
             AC::PR_SET_CODEOWNER, AC::PR_UNSET_CODEOWNER, AC::PR_SET_CODEOWNER_WITH_ASSIGN
          meta['score']         = payload[:score]         if payload.key?(:score)
          meta['reviewer_name'] = payload[:reviewer_name] if payload.key?(:reviewer_name)
        end

        meta.presence
      end

      def string_or_nil(val)
        return nil if val.nil?
        val.to_s.presence
      end
    end
  end
end
