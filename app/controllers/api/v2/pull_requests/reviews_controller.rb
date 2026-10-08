# frozen_string_literal: true

# Reviewer verdicts on a pull request, in the order reviewers were added.
# Submitting a review reuses Repos::PullRequests::ReviewSubmitService (same as
# the Web "Finish your review" form): only an assigned reviewer other than the
# author may review an open pull request (403 otherwise).
class Api::V2::PullRequests::ReviewsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::PullRequests::Scoped

  requires_scope 'pull_request:read'
  requires_scope 'pull_request:write', only: :create

  EVENTS = ::Repos::PullRequests::ReviewSubmitService::EVENTS

  before_action :load_pull_request

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/reviews
  def index
    render_collection(@pull_request.pr_reviewers.reviewers.includes(:user).order(:id), as: :review)
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/reviews
  # Answers the current user's review row with its new verdict
  def create
    return invalid_enum(:event, EVENTS) unless EVENTS.include?(params[:event])
    return forbidden unless @pull_request.can_review?(current_user)

    result = ::Repos::PullRequests::ReviewSubmitService.new(@repo, current_user, @pull_request)
                                                       .call(event: params[:event], body: params[:body])
    return validation_failed(result[:message]) unless result[:status]

    render_resource(@pull_request.pr_reviewers.reviewers.includes(:user).find_by!(user_id: current_user.id), as: :review)
  end
end
