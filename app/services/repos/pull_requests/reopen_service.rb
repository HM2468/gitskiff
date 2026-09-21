# frozen_string_literal: true

module Repos
  module PullRequests
    # Reopens a closed pull request after validating that the source branch still exists.
    #
    # Usage:
    #   result = Repos::PullRequests::ReopenService.new(repo, current_user, {}, pr).call
    #   result.success?  # => true / false
    class ReopenService < BaseService
      def initialize(repo, current_user, params, pull_request)
        super(repo, current_user, params)
        self.pull_request = pull_request
      end

      def call
        unless pull_request.closed?
          return error(I18n.t('repos.pull_requests.errors.not_closed'))
        end

        return error(I18n.t('repos.pull_requests.errors.source_branch_missing', branch: ''))           unless source_branch_present?

        return error(pull_request.errors.full_messages.first) unless repos_and_branches_valid?

        # UpdateService recomputes check_state on save, picking up any policy
        # changes made while the PR was closed.
        Repos::PullRequests::UpdateService.new(repo, current_user, { state_event: :reopen }).call(pull_request)
        success(payload: { pull_request: })
      end

      private

      def source_branch_present?
        repo.pull_requests.find_by(id: pull_request.id)&.source.present?
      end
    end
  end
end
