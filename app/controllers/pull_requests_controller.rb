# frozen_string_literal: true

class PullRequestsController < ApplicationController
  before_action :authenticate_user!
  before_action :load_repo, only: :index

  HTML_PER_PAGE = 25
  JSON_PER_PAGE = 5

  # GET /dashboard/pull_requests          (cross-repo dashboard)
  # GET /:owner/:repo_path/pulls          (single-repo list)
  def index
    respond_to do |format|
      format.html { render_html }
      format.json { render_json }
    end
  end

  private

  def load_repo
    return unless params[:owner].present? && params[:repo_path].present?

    @repo = Repo.find_with_namespace("#{params[:owner]}/#{params[:repo_path]}")
    render_404 unless @repo
  end

  # ── HTML ─────────────────────────────────────────────────────────────────

  def render_html
    result = PullRequests::ListService.new(current_user, index_params).execute(repo: @repo)

    @prs          = result[:prs].distinct
                                .includes(:author, :labels, :milestone, :repo)
                                .page(params[:page]).per(HTML_PER_PAGE)
    @open_count   = result[:open_count]
    @merged_count = result[:merged_count]
    @closed_count = result[:closed_count]
    @state        = (index_params[:state].presence || 'open')
    @filters      = index_params.to_h.compact_blank

    render :index
  end

  # ── JSON (dashboard sidebar widget) ────────────────────────────────────────

  def render_json
    result = PullRequests::ListService.new(current_user, { scope: 'all' }).execute(repo: @repo)

    prs = result[:prs].distinct
                      .reorder('pull_requests.updated_at desc')
                      .page(params[:page]).per(JSON_PER_PAGE)

    render json: {
      items:        PullRequestSerializer.new(prs).as_json.map(&:deep_stringify_keys),
      open_count:   result[:open_count],
      merged_count: result[:merged_count],
      closed_count: result[:closed_count]
    }
  end

  def index_params
    params.permit(:state, :author_id, :assignee_id, :milestone_id,
                  :label_ids, :single_label_id, :search, :sort, :direction,
                  :page, :per_page)
  end
end
