# frozen_string_literal: true

# Submitted reviews of a pull request (PrReview rows, oldest first; reviews
# are appended, never rewritten). Submitting reuses
# Repos::PullRequests::ReviewSubmitService (same as the Web "Finish your
# review" form): it needs Repo Developer on the repository (RepoPolicy#review!)
# and only an assigned reviewer other than the author may review an open pull
# request (403 otherwise). commit_id is the head the review is for; an older
# one answers 409 with the current head.
class Api::V2::PullRequests::ReviewsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::PullRequests::Scoped

  requires_scope 'pull_request:read'
  requires_scope 'pull_request:write', only: :create

  EVENTS = ::Repos::PullRequests::ReviewSubmitService::EVENTS

  before_action :load_pull_request

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/reviews
  def index
    reviews = @pull_request.pr_reviews.submitted.includes(:author, :dismissed_by).order(:id)
    render_collection(reviews, as: :review, context: { latest_verdict_ids: PrReview.latest_verdict_ids(@pull_request.id) })
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/reviews
  # Answers the new review
  def create
    return invalid_enum(:event, EVENTS) unless EVENTS.include?(params[:event])
    return forbidden unless RepoPolicy.new(current_user, @repo).review!
    return forbidden unless @pull_request.can_review?(current_user)

    result = ::Repos::PullRequests::ReviewSubmitService.new(@repo, current_user, @pull_request)
                                                       .call(event: params[:event], body: params[:body],
                                                             head_sha: params[:commit_id])
    return stale_head(result) if result[:code] == :stale_head
    return validation_failed(result[:message]) unless result[:status]

    render_resource(result[:review], as: :review, context: { latest_verdict_ids: PrReview.latest_verdict_ids(@pull_request.id) })
  end

  private

  def stale_head(result)
    render_api_error(code: 'conflict', status: :conflict, message: result[:message],
                     details: { head_sha: [ result[:head_sha] ] })
  end
end
