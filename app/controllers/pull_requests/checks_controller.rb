# frozen_string_literal: true

module PullRequests
  # The CI/CD checks of a pull request's current head (docs/cicd_design.md
  # 9.4): the checks tab panel and the merge box (summary and required-check
  # gate) are Turbo Frames that reload themselves after a cicd_refresh
  # broadcast, each request rendered for the viewer; rerun requires
  # repository write access.
  class ChecksController < Repos::BaseController
    before_action :load_pull_request

    # GET /:namespace/:repo_path/pull/:iid/checks
    def show
      render partial: 'repos/pull_requests/checks_panel', locals: panel_locals
    end

    # GET /:namespace/:repo_path/pull/:iid/merge_box
    # The same assigns Repos::PullRequestsController#show gives the merge box
    def merge_box
      @can_update = can?(current_user, :update, @pull_request)
      @can_merge = can?(current_user, :accept_pr, @pull_request)
      @can_revert = can?(current_user, :revert, @pull_request)
      @cicd_gate = PullRequests::CheckGate.new(@pull_request).call
      @cicd_visible = Cicd::RepositoryAccess.enabled?(@repo)
      @cicd_checks = Cicd::PullRequestChecks.new(@pull_request, required: @cicd_gate.required_names) if @cicd_visible
      render partial: 'repos/pull_requests/merge_box_frame', locals: { pull_request: @pull_request }
    end

    # POST /:namespace/:repo_path/pull/:iid/checks/rerun
    # job_id, mode (all / failed / single), check_key (single), request_id
    def rerun
      return render_403 unless can_rerun?

      job = Cicd::RepositoryAccess.bindings(@repo).find_by(id: params[:job_id])
      return render_404 unless job && Cicd::Rerun::MODES.include?(params[:mode])

      main = Cicd::Rerun.call(job:, pull_request: @pull_request, mode: params[:mode], check_key: params[:check_key],
                              request_id: params[:request_id].to_s, user: current_user)
      notice = main ? t('cicd.rerun_queued') : t('cicd.nothing_to_rerun')
      return render(partial: 'repos/pull_requests/checks_panel', locals: panel_locals.merge(notice:)) if turbo_frame_request?

      redirect_to "#{repo_pull_request_path(params[:namespace], params[:repo_path], iid: @pull_request.iid)}#tab=checks", notice:
    rescue ArgumentError
      render_404
    end

    private

    def load_pull_request
      @pull_request = @repo.pull_requests.find_by!(iid: params[:iid].to_s[Gitskiff::Regex::ONLY_DIGITS])
      render_403 unless can?(current_user, :read, @pull_request)
    end

    def can_rerun? = @pull_request.opened? && can?(current_user, :push_code, @repo)

    def panel_locals
      required = PullRequests::CheckGate.new(@pull_request).call.required_names
      { checks: Cicd::PullRequestChecks.new(@pull_request, required:), pull_request: @pull_request, can_rerun: can_rerun?, notice: nil }
    end
  end
end
