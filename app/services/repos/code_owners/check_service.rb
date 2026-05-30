# frozen_string_literal: true

module Repos
  module CodeOwners
    # Runs CODEOWNERS assignment with a distributed lock to prevent concurrent execution.
    #
    # Multiple events can trigger assignment in quick succession (e.g. force-push
    # followed immediately by a review submission). The lock ensures only one
    # assignment run is active at a time per pull request.
    #
    # Usage:
    #   Repos::CodeOwners::CheckService.new(pull_request).call
    class CheckService
      def initialize(pull_request)
        @pull_request = pull_request
      end

      def call
        return if locked?

        lock
        Repos::CodeOwners::AssignService.new(@pull_request).call
      ensure
        unlock
      end

      private

      def locked?
        Rails.cache.exist?(@pull_request.code_owner_lock_key)
      end

      def lock
        Rails.cache.write(@pull_request.code_owner_lock_key, true)
      end

      def unlock
        Rails.cache.delete(@pull_request.code_owner_lock_key)
      end
    end
  end
end
