# frozen_string_literal: true

module PullRequests
  # Reviewer actions on a pull request: approve, request changes, mark
  # neutral, and reset a previously-submitted result. Wraps
  # Repos::PullRequests::ReviewService, which already implemented this logic
  # with no HTTP entry point.
  class ReviewsController < RepoResourceController
    before_action :authenticate_user!
    before_action :load_pull_request

    def accept
      render_result review_service.accept_check(force_accept: params[:force_accept].present?)
    end

    def reject
      render_result review_service.reject_check
    end

    def neutral
      render_result review_service.neutral_check
    end

    def reset
      render_result review_service.reset_check(target_id: params[:target_id])
    end

    def dismiss
      render_result review_service.dismiss(target_id: params[:target_id])
    end

    # GitHub-style "Finish your review": optional comment body plus the verdict
    def submit
      render_result Repos::PullRequests::ReviewSubmitService.new(@repo, current_user, @pull_request)
                                                            .call(event: params[:event], body: params[:body])
    end

    private

    def load_pull_request
      @pull_request = @repo.pull_requests.find_by!(iid: params[:iid])
    end

    def review_service
      Repos::PullRequests::ReviewService.new(@repo, current_user, params, @pull_request)
    end

    def render_result(result)
      status = result[:status] ? :ok : :unprocessable_entity
      render json: result, status:
    end
  end
end
