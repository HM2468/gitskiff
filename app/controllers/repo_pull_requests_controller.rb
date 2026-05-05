# frozen_string_literal: true

class RepoPullRequestsController < RepoResourceController
  before_action :authenticate_user!

  # GET /:owner/:repo_path/pull/new
  def new
    @base_branch    = params[:base]    || @repo.default_branch
    @compare_branch = params[:compare] || @repo.default_branch
    @pull_request   = PullRequest.new(
      source_branch: @compare_branch,
      target_branch: @base_branch,
      source_repo:   @repo.id,
      repo_id:       @repo.id
    )
    @suggested_title = @compare_branch.to_s.gsub(/[-_]/, ' ').capitalize
  end

  # POST /:owner/:repo_path/pull
  def create
    result = PullRequests::CreateService.new(
      @repo, current_user, pull_request_params
    ).execute
    if result.persisted?
      redirect_to repo_path(@repo.owner_name, @repo.path), notice: t('repos.pull_requests.create.success')
    else
      @pull_request = result
      @base_branch    = result.target_branch
      @compare_branch = result.source_branch
      @suggested_title = params.dig(:pull_request, :title)
      render :new, status: :unprocessable_entity
    end
  end

  private

  def pull_request_params
    p = params.require(:pull_request).permit(
      :title, :body, :source_branch, :target_branch,
      :draft, :prune_branch, :close_related_ticket
    ).to_h.symbolize_keys
    p[:source_repo] = @repo.id
    p
  end
end
