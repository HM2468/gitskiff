# frozen_string_literal: true

module PullRequests
  # Resolve/unresolve a diff-position comment thread. Anyone who can modify
  # the pull request (author, reviewer, or repo admin) may toggle this —
  # mirrors GitHub's "Resolve conversation" permission model.
  class DiffPositionsController < RepoResourceController
    before_action :authenticate_user!
    before_action :set_diff_position

    def resolve
      authorize_modify!
      Repos::PullRequests::DiffPosition::ResolveService.new(
        @diff_position, resolved: true, current_user:
      ).call
      render json: resolved_payload
    end

    def unresolve
      authorize_modify!
      Repos::PullRequests::DiffPosition::ResolveService.new(
        @diff_position, resolved: false, current_user:
      ).call
      render json: resolved_payload
    end

    private

    def set_diff_position
      @diff_position = ::DiffPosition.find(params[:id])
      render_404 and return unless @diff_position.pull_request&.repo_id == @repo.id
    end

    def authorize_modify!
      render_403 unless can?(current_user, :modify_pull_request, @diff_position.pull_request)
    end

    def resolved_payload
      @diff_position.reload
      {
        resolved_state: @diff_position.resolved_state,
        resolved_user: @diff_position.resolved_user && {
          id: @diff_position.resolved_user.id,
          name: @diff_position.resolved_user.name
        }
      }
    end
  end
end
