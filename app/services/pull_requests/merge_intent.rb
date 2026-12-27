# frozen_string_literal: true

module PullRequests
  # The write-ahead record of a merge: saved on pr_infos before the target
  # branch moves, and turned into the merged state by FinalizeMergeService.
  # Git and the database cannot commit together, so whatever happens between
  # the two, the intent says what to look for in the target branch.
  class MergeIntent
    # An intent younger than this belongs to a merge that may still be running
    STALE_AFTER = 5.minutes

    Busy = Class.new(StandardError)

    class << self
      # base: the target tip the merge starts from (nil when unknown), tip: the
      # commit the target branch moves to
      def record!(pull_request, base:, tip:, method:, user_id:)
        pull_request.with_lock do
          raise Busy unless pull_request.opened?

          info = PrInfo.find_or_create_by!(pull_request_id: pull_request.id)
          current = info.merge_intent
          raise Busy if current.present? && current['tip'] != tip && !stale?(current)

          info.update_columns(merge_intent: { 'base' => base, 'tip' => tip, 'method' => method,
                                              'user_id' => user_id, 'started_at' => Time.current.iso8601 })
        end
      end

      # Only the caller's own intent: a concurrent merge keeps its record
      def clear!(pull_request, tip:)
        info = PrInfo.find_by(pull_request_id: pull_request.id)
        info.update_columns(merge_intent: nil) if info&.merge_intent&.fetch('tip') == tip
      end

      def stale?(intent)
        Time.zone.iso8601(intent['started_at']) < STALE_AFTER.ago
      end
    end
  end
end
