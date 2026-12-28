# frozen_string_literal: true

# The last resort behind the merge itself and the post-receive refresh: an
# intent nobody finalized (the process died, the callback was lost) is finalized
# when its commit is in the target branch and dropped otherwise.
class PullRequests::SettleMergeIntentsJob < ApplicationJob
  queue_as :common

  def perform
    PrInfo.where.not(merge_intent: nil).find_each do |info|
      intent = info.merge_intent
      next unless PullRequests::MergeIntent.stale?(intent)

      pull_request = info.pull_request
      next info.update_columns(merge_intent: nil) if pull_request&.repo.nil?
      next if PullRequests::FinalizeMergeService.new(pull_request).call

      PullRequests::MergeIntent.clear!(pull_request, tip: intent['tip'])
    rescue StandardError => e
      Gitskiff::AppLogger.error("#{self.class.name} pr_info=#{info.id}: #{e.class}: #{e.message}")
    end
  end
end
