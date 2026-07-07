# frozen_string_literal: true

module Repos
  module Settings
    class UpdateVisibilityService < Service::RepoBase
      VALID_VISIBILITIES = %w[public private internal].freeze

      def call
        new_visibility = params[:visibility].to_s
        return error('Invalid visibility') unless VALID_VISIBILITIES.include?(new_visibility)
        return success if repo.visibility == new_visibility

        old_visibility = repo.visibility
        repo.visibility = new_visibility
        return error(repo.errors.full_messages.join(', ')) unless repo.save

        OperateLogs::Writers.record(
          repo, user: current_user,
          action: OperateLogs::ActionCode::REPO_CHANGE_VISIBILITY,
          before_change_value: old_visibility,
          after_change_value:  new_visibility
        )
        success
      rescue => e
        error(e.message)
      end
    end
  end
end
