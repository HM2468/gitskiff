# frozen_string_literal: true

class PullRequestsController < ApplicationController
  layout :pull_requests_layout

  # When accessed under a repo scope (:owner/:repo_path/pulls),
  # RepoResourceController's before_actions handle load_repo, auth, etc.
  # We swap the layout and run those hooks only when a repo is present.
  before_action :maybe_use_repo_context
  before_action :authenticate_user!

  HTML_PER_PAGE = 25
  JSON_PER_PAGE = 5

  # GET /pull_requests
  # GET /:namespace/:repo_path/pulls
  def index
    respond_to do |format|
      format.html { render_html }
      format.json { render_json }
    end
  end

  private

  # Repo context setup

  def maybe_use_repo_context
    return unless params[:namespace].present? && params[:repo_path].present?

    id = "#{params[:namespace]}/#{params[:repo_path]}"
    @repo = Repo.find_with_namespace(id.to_s.delete_suffix('.git'))

    unless @repo
      render_404 and return
    end

    unless @repo.visibility_public? || (current_user && can?(current_user, :read, @repo))
      logged_in? ? render_403 : login_required
      return
    end

    @repository = @repo.repository
    @repo_open_tickets_count       = @repo.issues.not_finished.count
    @repo_open_pull_requests_count = @repo.pull_requests.opened.count
  end

  def pull_requests_layout
    @repo.present? ? 'repo' : 'application'
  end

  # HTML

  def render_html
    @state = index_params[:state].presence || 'open'

    # Counts must come from the scope BEFORE the state filter, otherwise the
    # inactive tabs always show 0.
    base   = Repos::PullRequests::ListService.new(
      current_user, index_params.to_h.merge(state: 'all')
    ).call(repo: @repo)
    counts = RepoPrStatistic.counts_by_pr_state(base)

    scope = case @state
            when 'closed' then base.closed
            when 'merged' then base.merged
            else               base.active
            end

    @prs          = scope.distinct
                         .includes(:author, :labels, :repo)
                         .page(params[:page]).per(HTML_PER_PAGE)
    @open_count   = counts[:opened_count]
    @merged_count = counts[:merged_count]
    @closed_count = counts[:closed_count]
    @filters      = index_params.to_h.compact_blank

    render :index
  end

  # JSON (dashboard sidebar widget)

  def render_json
    scope = Repos::PullRequests::ListService.new(current_user, { scope: 'all' }).call(repo: @repo)
    counts = RepoPrStatistic.counts_by_pr_state(scope)

    prs = scope.distinct
               .reorder('pull_requests.updated_at desc')
               .page(params[:page]).per(JSON_PER_PAGE)

    render json: {
      items:        PullRequestSerializer.new(prs).as_json.map(&:deep_stringify_keys),
      open_count:   counts[:opened_count],
      merged_count: counts[:merged_count],
      closed_count: counts[:closed_count]
    }
  end

  def index_params
    params.permit(:state, :author_id, :reviewer_id,
                  :label_ids, :single_label_id, :search, :sort, :direction,
                  :page, :per_page)
  end
end
