# frozen_string_literal: true

module Repos
  module PullRequests
    # Toggles the draft state of a pull request on or off.
    #
    # Usage:
    #   result = Repos::PullRequests::ToggleDraftService.new(repo, current_user, {}, pull_request).call(draft: true)
    #   result  # => true (success) / false (failure)
    class ToggleDraftService < Service::RepoBase
      def initialize(repo, current_user, params, pull_request)
        super(repo, current_user, params)
        @pull_request = pull_request
      end

      # @param draft [Boolean] target draft state
      # @return [Boolean]
      def call(draft:)
        if @pull_request.update(draft:, updated_by_id: current_user.id)
          log_type = @pull_request.draft? ? 'change_draft' : 'cancel_draft'
          @pull_request.create_operation_log(log_type)
          EventBus.publish(@pull_request.draft? ? 'pull_request.draft_set' : 'pull_request.draft_cancelled',
                           actor: current_user, subject: @pull_request, team: @pull_request.team)
          true
        else
          false
        end
      end
    end
  end
end
