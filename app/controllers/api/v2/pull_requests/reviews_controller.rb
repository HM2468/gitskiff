# frozen_string_literal: true

# Read-only reviewer verdicts on a pull request, in the order reviewers were added.
class Api::V2::PullRequests::ReviewsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::PullRequests::Scoped

  requires_scope 'pull_request:read'

  before_action :load_pull_request

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/reviews
  def index
    render_collection(@pull_request.pr_reviewers.reviewers.includes(:user).order(:id), as: :review)
  end
end
