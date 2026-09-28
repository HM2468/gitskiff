# frozen_string_literal: true

# Read-only pull request comments (conversation and inline), oldest first.
class Api::V2::PullRequests::CommentsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::PullRequests::Scoped

  requires_scope 'pull_request:read'

  before_action :load_pull_request

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/comments
  def index
    comments = ::Repos::PullRequests::CommentListService.new(@pull_request, current_user).call
    render_collection(comments, as: :comment)
  end
end
