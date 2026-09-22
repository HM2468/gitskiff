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

    # GitHub-style "Finish your review": one call carrying an optional comment
    # body plus the review verdict (comment / approve / request_changes).
    # can_review? is the shared guard with the Submit review render condition.
    def submit
      unless @pull_request.can_review?(current_user)
        return render_result({ status: false, message: I18n.t('repos.pull_requests.review.submit_not_reviewer') })
      end

      body = params[:body].to_s.strip

      result =
        case params[:event]
        when 'comment'
          if body.blank?
            { status: false, message: I18n.t('repos.pull_requests.review.comment_required') }
          else
            { status: true, message: I18n.t('repos.pull_requests.review.submitted') }
          end
        when 'approve'
          review_service.accept_check
        when 'request_changes'
          review_service.reject_check
        else
          { status: false, message: 'Unknown review event' }
        end

      if result[:status] && body.present?
        comment = Comments::CreateService.new(@repo, current_user, {
          comment: { body:, target_id: @pull_request.id, target_type: 'PullRequest', repo_id: @repo.id }
        }).call
        result = { status: false, message: comment.errors.full_messages.join(', ') } unless comment.persisted?
      end

      render_result(result)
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
