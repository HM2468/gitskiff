# frozen_string_literal: true

module PullRequests
  # The one place a pull request becomes merged. It records what the merge
  # intent describes once the tip is in the target branch: the commits the
  # target branch gained and the merged state, in one transaction. Idempotent —
  # the merge itself, the post-receive refresh and SettleMergeIntentsJob all
  # call it, in any order.
  class FinalizeMergeService
    def initialize(pull_request)
      @pull_request = pull_request
    end

    # true when the pull request is merged, false when the recorded tip is not
    # in the target branch (the branch never moved, or it was rewritten)
    def call
      finalized = false
      merged = @pull_request.with_lock { finalized = finalize }
      @pull_request.destroy_source_branch if finalized == :now
      merged.present?
    end

    private

    def finalize
      info = PrInfo.find_by(pull_request_id: @pull_request.id)
      intent = info&.merge_intent
      return (@pull_request.merged? ? :before : false) if intent.blank?

      if @pull_request.merged? && info.merged_commit_shas.present?
        info.update_columns(merge_intent: nil)
        return :before
      end
      return false unless landed?(intent['tip'])

      record_range(info, intent['base'], intent['tip'])
      mark_merged(intent)
    end

    def record_range(info, base, tip)
      commits = range_commits(base, tip)
      info.update_columns(merged_base_sha: (base if commits.present?), merged_commit_shas: commits,
                          merge_intent: nil)
    end

    # Oldest first, so the last one is the tip. Empty when base is unknown or
    # not below the tip: such a merge cannot be reverted
    def range_commits(base, tip)
      return [] if base.blank? || !repository.ancestor?(base, tip)

      repository.gitaly_commit_client.list_commits([ tip, "^#{base}" ], reverse: true).map(&:id)
    end

    def mark_merged(intent)
      if @pull_request.merged?
        @pull_request.update_columns(merge_commit_sha: intent['tip'])
        return :before
      end

      # Closed while the merge was in flight: the commits are in the target
      # branch all the same
      @pull_request.reopen! if @pull_request.closed?
      @pull_request.merge_method = intent['method']
      @pull_request.merge_by_commit(intent['user_id'], intent['tip'])
      :now
    end

    def landed?(tip)
      branch = repository.find_branch(@pull_request.target_branch)
      # A refused merge or rebase discards its commits with the quarantine, and
      # asking the ancestry of a missing object is an error
      branch.present? && repository.commit(tip).present? && repository.ancestor?(tip, branch.target)
    end

    def repository
      @pull_request.repo.repository.raw_repository
    end
  end
end
