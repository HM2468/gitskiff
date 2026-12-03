# frozen_string_literal: true

module PullRequests
  # Reviewer actions on a pull request: submit a review (the "Finish your
  # review" form), the approve / request changes / comment shortcuts, and
  # dismissing a standing verdict (the reviewer's own, or anyone's for a repo
  # admin). Reviews are appended, never rewritten (see PrReviewable).
  class ReviewsController < RepoResourceController
    before_action :authenticate_user!
    before_action :load_pull_request
    before_action :authorize_review!, only: %i[accept reject neutral submit]

    def accept
      render_result review_service.accept_check
    end

    def reject
      render_result review_service.reject_check
    end

    def neutral
      render_result review_service.neutral_check
    end

    def dismiss
      render_result review_service.dismiss(target_id: params[:target_id])
    end

    # GitHub-style "Finish your review": optional comment body plus the
    # verdict, for the head the page showed (head_sha). A newer head answers
    # 409 with it; the form asks to confirm and resubmits for that head.
    def submit
      render_result Repos::PullRequests::ReviewSubmitService.new(@repo, current_user, @pull_request)
                                                            .call(event: params[:event], body: params[:body],
                                                                  head_sha: params[:head_sha])
    end

    private

    # Submitting a review is Repo Developer and above (RepoPolicy#review!);
    # dismissing somebody else's verdict is the service's own check (Repo Admin)
    def authorize_review!
      render_403 unless can?(current_user, :review, @repo)
    end

    def load_pull_request
      @pull_request = @repo.pull_requests.find_by!(iid: params[:iid])
    end

    def review_service
      Repos::PullRequests::ReviewService.new(@repo, current_user, params, @pull_request)
    end

    def render_result(result)
      status = if result[:status] then :ok
               elsif result[:code] == :stale_head then :conflict
               else :unprocessable_entity
               end
      render json: result.except(:review), status:
    end
  end
end
