# frozen_string_literal: true

class Repos::CicdController < Repos::BaseController
  before_action :require_cicd!

  def index
    @runs = @repo.check_runs.pipelines.includes(:child_runs).latest_first
    @runs = @runs.where(head_sha: params[:sha]) if params[:sha].present?
    @runs = @runs.where(ref: params[:ref]) if params[:ref].present?
    @runs = @runs.where(status: params[:status]) if Checks::Run::STATUSES.include?(params[:status])
    @runs = @runs.page(page_param).per(PAGE_SIZE_LG)
  end

  def show
    @run = @repo.check_runs.find(params[:id])
    @run = @run.parent_run if @run.parent_run
    @checks = @run.child_runs.order(:check_key, :id)
  end

  private

  def require_cicd!
    render_404 unless Cicd::RepositoryAccess.enabled?(@repo)
  end
end
