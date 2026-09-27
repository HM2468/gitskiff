# frozen_string_literal: true

class Api::V2::ReposController < Api::BaseController
  requires_scope 'repo:read'

  before_action :load_repo

  # GET /api/v2/repos/*repo_path/summary
  def summary
    result = Repos::SummaryService.new(@repo, current_user, ref: params[:ref]).call
    render json: RepoSummarySerializer.new(result).as_json
  end

  # GET /api/v2/repos/*repo_path/tree/*ref_and_path
  def tree
    result = Repos::TreeService.new(@repo, current_user, ref_and_path: params[:ref_and_path]).call
    return render_error(result[:message], result[:http_status] || :unprocessable_entity) if result[:status] == :error
    render json: RepoTreeSerializer.new(result).as_json
  end

  # GET /api/v2/repos/*repo_path/logs_tree/*ref_and_path
  def logs_tree
    result = Repos::LogsTreeService.new(
      @repo, current_user,
      ref_and_path: params[:ref_and_path],
      offset:       params[:offset].to_i
    ).call
    return render_error(result[:message], result[:http_status] || :unprocessable_entity) if result[:status] == :error
    render json: RepoLogsTreeSerializer.new(result).as_json
  end

  private

  def load_repo
    @repo = Repo.find_with_namespace(params[:repo_path])
    return not_found unless @repo
    render json: { message: '403 Forbidden' }, status: :forbidden unless can?(current_user, :read, @repo)
  end
end
