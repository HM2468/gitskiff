# frozen_string_literal: true

# Read-only repo pull requests: list, detail, commits and changed files.
class Api::V2::PullRequestsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::PullRequests::Scoped

  requires_scope 'pull_request:read'

  STATES = %w[open closed merged all].freeze
  SORTS  = { 'created' => nil, 'updated' => 'latest_updated' }.freeze
  DIRECTIONS = %w[asc desc].freeze

  before_action :load_pull_request, except: :index

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls
  def index
    errors = list_param_errors
    return validation_failed('Invalid parameters', errors) if errors.any?

    pull_requests = ::Repos::PullRequests::ListService.new(current_user, list_params).call(repo: @repo)
    render_collection(pull_requests.includes(:author, :labels, repo: :namespace), as: :pull_request)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid
  def show
    @pull_request.check_mergeability
    ActiveRecord::Associations::Preloader.new(
      records: [ @pull_request ],
      associations: [ :pr_info, :labels, { pr_reviewers: :user, merged_log: :user } ]
    ).call
    render_resource(@pull_request, as: :pull_request, with_traits: :detail)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/commits
  def commits
    render_collection(@pull_request.commits.to_a, as: :commit)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/files
  def files
    return render_page([]) unless @pull_request.valid_diffs?

    render_collection(@pull_request.diffs.diff_files.to_a, as: :diff_file)
  end

  private

  def list_param_errors
    errors = {}
    errors[:state]     = "must be one of #{STATES.join(', ')}" if params[:state].present? && STATES.exclude?(params[:state])
    errors[:sort]      = "must be one of #{SORTS.keys.join(', ')}" if params[:sort].present? && !SORTS.key?(params[:sort])
    errors[:direction] = "must be one of #{DIRECTIONS.join(', ')}" if params[:direction].present? && DIRECTIONS.exclude?(params[:direction])
    errors
  end

  # Maps API query params onto ListService's filter options. Unknown author /
  # reviewer usernames match nothing rather than being ignored.
  def list_params
    state = params[:state].presence || 'open'
    {
      state:          (state unless state == 'all'),
      author_id:      params[:author].presence && user_id_for(params[:author]),
      reviewer_id:    params[:reviewer].presence && user_id_for(params[:reviewer]),
      label_name:     params[:label].presence,
      search:         params[:search].presence,
      sort:           SORTS[params[:sort]],
      sort_direction: params[:direction].presence || 'desc'
    }.compact
  end

  def user_id_for(username)
    User.find_by(username:)&.id || 0
  end
end
