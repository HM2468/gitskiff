# frozen_string_literal: true

module Repos
  module CodeOwners
    # Synchronises the code owner review assignments for a pull request.
    #
    # For each code owner matched by MatchService:
    #   - Ensures the owner has a reviewer assignment on the PR
    #   - Attaches the matching CODEOWNERS rule as duty metadata
    #
    # For reviewers who were previously assigned as code owners but are no longer
    # matched (e.g. because CODEOWNERS file changed), their duty is revoked.
    #
    # Updates the PR check state:
    #   - Starts a check when owners are pending but check is off
    #   - Stops a check when no pending owners remain
    #   - Re-checks when the approved state no longer satisfies the poll threshold
    #
    # Usage:
    #   Repos::CodeOwners::AssignService.new(pull_request).call
    #
    # notify: false when the PR is being created: pull_request.created already
    # notifies every reviewer, code owners included.
    class AssignService
      def initialize(pull_request, notify: true)
        @pull_request = pull_request
        @notify       = notify
      end

      def call
        return unless Setting.access_codeowner?(@pull_request.repo_id)

        sync_owner_reviewers
        revoke_stale_owners
        refresh_check_state
      end

      private

      def sync_owner_reviewers
        code_owners.each do |owner|
          user   = owner[:user]
          reviewer = @pull_request.pr_reviewers.reviewers.find_by(user_id: user.id)

          unless reviewer
            reviewer = @pull_request.add_reviewer(user.id, is_code_owner: true, notify: @notify)
          end

          reviewer.add_code_owner(owner, new_reviewer: reviewer.new_record?)
        end
      end

      def revoke_stale_owners
        current_owner_ids = code_owners.map { |o| o[:user].id }

        @pull_request.pr_reviewers.reviewers.each do |reviewer|
          next if reviewer.code_owner_duty.blank?
          next if current_owner_ids.include?(reviewer.user_id)

          reviewer.code_owner_duty.destroy
        end
      end

      def refresh_check_state
        case @pull_request.check_state&.to_sym
        when :check_off
          @pull_request.start_check! if @pull_request.code_owner_pr_reviewers.pendings.any?
        when :check_pending
          @pull_request.stop_check! if @pull_request.review_poll_passed?
        when :check_approved
          @pull_request.re_check! unless @pull_request.review_poll_passed?
        end
      end

      def code_owners
        @code_owners ||= Repos::CodeOwners::MatchService.new(@pull_request).fetch
      end
    end
  end
end
