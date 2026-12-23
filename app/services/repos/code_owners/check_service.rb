# frozen_string_literal: true

module Repos
  module CodeOwners
    # Runs CODEOWNERS assignment with a distributed lock to prevent concurrent execution.
    #
    # Multiple events can trigger assignment in quick succession (e.g. force-push
    # followed immediately by a review submission). The lock ensures only one
    # assignment run is active at a time per pull request.
    #
    # The key is also what PullRequest#code_owner_checking? reads, and the merge
    # gate refuses while it is held. So the lock is taken in one atomic write
    # with a TTL — exist? then write let two runs in, and a run that died
    # between lock and unlock held the pull request's check, and its merge,
    # forever — and released only by the run that took it: one that found the
    # lock held used to delete the running check's lock on its way out.
    #
    # Usage:
    #   Repos::CodeOwners::CheckService.new(pull_request).call
    class CheckService
      # Well over any assignment run; it ends a lock whose run died
      LOCK_TTL = 2.minutes

      def initialize(pull_request)
        @pull_request = pull_request
      end

      def call
        # The token marks the lock as this run's (unlock compares it)
        @token = SecureRandom.hex(8)
        return unless Rails.cache.write(@pull_request.code_owner_lock_key, @token, unless_exist: true, expires_in: LOCK_TTL)

        Repos::CodeOwners::AssignService.new(@pull_request).call
      ensure
        unlock
      end

      private

      # Not the lock of a later run that took over once this one's TTL ran out
      def unlock
        return unless @token && Rails.cache.read(@pull_request.code_owner_lock_key) == @token

        Rails.cache.delete(@pull_request.code_owner_lock_key)
      end
    end
  end
end
