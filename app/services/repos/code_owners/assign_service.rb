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
    # If the PR uses a score strategy and the revoked reviewer has a zero score,
    # the assignment is deleted entirely.
    #
    # Updates the PR check state:
    #   - Starts a check when owners are pending but check is off
    #   - Stops a check when no pending owners remain
    #   - Re-checks when the approved state no longer satisfies the poll threshold
    #
    # Usage:
    #   Repos::CodeOwners::AssignService.new(pull_request).call
    class AssignService
      def initialize(pull_request)
        @pull_request = pull_request
      end

      def call
        return unless Setting.access_codeowner?(@pull_request.repo_id)

        assign_owners
        revoke_stale_owners
        refresh_check_state
      end

      private

      def assign_owners
        code_owners.each do |owner|
          user   = owner[:user]
          assign = @pull_request.assigns.reviewers.find_by(user_id: user.id)

          unless assign
            assign = @pull_request.add_reviewer(user.id, is_code_owner: true)
          end

          assign.add_code_owner(owner, new_assign: assign.new_record?)
        end
      end

      def revoke_stale_owners
        current_owner_ids = code_owners.map { |o| o[:user].id }

        @pull_request.assigns.reviewers.each do |reviewer|
          next if reviewer.code_owner_duty.blank?
          next if current_owner_ids.include?(reviewer.user_id)

          reviewer.code_owner_duty.destroy
          reviewer.delete if @pull_request.score_strategy? && reviewer.score.zero?
        end
      end

      def refresh_check_state
        case @pull_request.check_state&.to_sym
        when :check_off
          @pull_request.start_check if @pull_request.code_owner_assigns.pendings.any?
        when :check_pending
          @pull_request.stop_check if @pull_request.check_assign_poll?
        when :check_approved
          @pull_request.re_check unless @pull_request.check_assign_poll?
        end
      end

      def code_owners
        @code_owners ||= Repos::CodeOwners::MatchService.new(@pull_request).fetch
      end
    end
  end
end
