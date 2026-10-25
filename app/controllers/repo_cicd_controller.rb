# frozen_string_literal: true

class RepoCicdController < RepoResourceController
  before_action :require_cicd!

  def index
    @runs = @repo.check_runs.latest_first
    @runs = @runs.where(head_sha: params[:sha]) if params[:sha].present?
    @runs = @runs.where(ref: params[:ref]) if params[:ref].present?
    @runs = @runs.where(status: params[:status]) if Checks::Run::STATUSES.include?(params[:status])
    @runs = @runs.page(page_param).per(PAGE_SIZE_LG)
  end

  def show
    @run = @repo.check_runs.find(params[:id])
    @steps = @run.steps.includes(:parent).order(:position, :id).page(page_param(:steps_page)).per(PAGE_SIZE_LG)
    @reports = @run.reports.order(:report_key).page(page_param(:reports_page)).per(PAGE_SIZE_LG)
    @artifacts = @run.artifacts.order(:id).page(page_param(:artifacts_page)).per(PAGE_SIZE_LG)
  end

  def environments
    @environments = @repo.deployment_environments.includes(:current_deployment).order(:name)
                         .page(page_param).per(PAGE_SIZE_LG)
  end

  def environment
    @environment = @repo.deployment_environments.find(params[:id])
    @deployments = @environment.deployments.order(created_at: :desc, id: :desc).page(page_param).per(PAGE_SIZE_LG)
  end

  def report
    @run = @repo.check_runs.find(params[:run_id])
    @report = @run.reports.find(params[:id])
    return unless @report.state == 'ready'

    @findings = @report.findings.order(:id).page(page_param(:findings_page)).per(PAGE_SIZE_LG)
    @tests = @report.test_results.order(:id).page(page_param(:tests_page)).per(PAGE_SIZE_LG)
    @metrics = @report.metrics.order(:key).page(page_param(:metrics_page)).per(PAGE_SIZE_LG)
  end

  private

  def require_cicd!
    render_404 unless Cicd::RepositoryAccess.enabled?(@repo)
  end
end
