# frozen_string_literal: true

class RepoPullRequestsController < RepoResourceController
  before_action :authenticate_user!
  before_action :require_pr_enabled!, only: %i[new create]

  # GET /:namespace/:repo_path/pull/new
  def new
    @base_branch    = params[:base]    || @repo.default_branch
    @compare_branch = params[:compare] || @repo.default_branch

    draft = load_draft(@base_branch, @compare_branch)

    @pull_request = Repos::PullRequests::BuildService.new(@repo, current_user, {
      source_branch: @compare_branch,
      target_branch: @base_branch,
      source_repo:   @repo.id,
      title:         draft[:title].presence || @compare_branch.to_s.gsub(/[-_]/, ' ').capitalize
    }).call

    @suggested_title = @pull_request.title
    @draft_body      = draft[:body]
    @draft_options   = draft

    load_compare_stats
  end

  # POST /:namespace/:repo_path/pull/draft
  def save_draft
    base_branch    = params[:base_branch].to_s
    compare_branch = params[:compare_branch].to_s
    write_draft(base_branch, compare_branch, draft_params)
    head :no_content
  end

  # GET /:namespace/:repo_path/pull/:iid
  def show
    @pull_request = @repo.pull_requests.find_by!(iid: params[:iid])
  end

  # POST /:namespace/:repo_path/pull
  def create
    result = Repos::PullRequests::CreateService.new(
      @repo, current_user, pull_request_params
    ).call

    if result.persisted?
      delete_draft(
        params.dig(:pull_request, :target_branch).to_s,
        params.dig(:pull_request, :source_branch).to_s
      )
      redirect_to repo_path(@repo.owner_name, @repo.path), notice: t('repos.pull_requests.create.success')
    else
      @pull_request    = result
      @base_branch     = result.target_branch
      @compare_branch  = result.source_branch
      @suggested_title = params.dig(:pull_request, :title)
      @draft_body      = params.dig(:pull_request, :body)
      @draft_options   = {}
      load_compare_stats
      render :new, status: :unprocessable_entity
    end
  end

  private

  DRAFT_TTL = 30.minutes

  def draft_key(base_branch, compare_branch)
    branch_digest = Digest::SHA256.hexdigest("#{compare_branch}:#{base_branch}")[0, 16]
    "pr_draft:#{current_user.id}:#{@repo.id}:#{branch_digest}"
  end

  def write_draft(base_branch, compare_branch, data)
    Rails.cache.write(draft_key(base_branch, compare_branch), data.to_json, expires_in: DRAFT_TTL)
  end

  def load_draft(base_branch, compare_branch)
    raw = Rails.cache.read(draft_key(base_branch, compare_branch))
    raw ? JSON.parse(raw, symbolize_names: true) : {}
  rescue
    {}
  end

  def delete_draft(base_branch, compare_branch)
    Rails.cache.delete(draft_key(base_branch, compare_branch))
  end

  def pull_request_params
    nested = params.fetch(:pull_request, {}).permit(
      :title, :body, :source_branch, :target_branch,
      :draft, :prune_branch, :close_related_ticket
    ).to_h.symbolize_keys

    # title and options may arrive at the top level when form_with uses url: without model:
    top_level = params.permit(:title, :draft, :prune_branch, :close_related_ticket).to_h.symbolize_keys

    p = top_level.merge(nested)
    p[:source_repo] = @repo.id
    p
  end

  def draft_params
    params.permit(:title, :body, :draft, :prune_branch, :close_related_ticket).to_h
  end

  def load_compare_stats
    compare = Git::CompareService.new(@repo, @compare_branch).call(@repo, @base_branch)
    @commit_count    = compare.commit_count
    @diff_file_count = compare.diffs(expanded: false).diff_files.size
  rescue => e
    Rails.logger.warn "PR compare stats failed — #{e.message}"
    @commit_count    = nil
    @diff_file_count = nil
  end

  def require_pr_enabled!
    return if @repo.pr_enabled?
    respond_to do |format|
      format.html { redirect_to repo_pull_requests_path(params[:namespace], params[:repo_path]), alert: t('repos.feature_disabled.pull_requests') }
      format.json { render json: { error: t('repos.feature_disabled.pull_requests') }, status: :forbidden }
    end
  end
end
