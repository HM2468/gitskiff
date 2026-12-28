# frozen_string_literal: true

# Repo Insights: one page per topic, switched via the insights flyout menu.
class Repos::InsightsController < Repos::BaseController
  before_action :load_service
  before_action :authorize_admin_repo!, only: :recount_size

  # GET /:namespace/:repo_path/insights
  def traffic
    @kpis = @service.traffic_kpis
    @access_trend = @service.access_trend
  end

  # GET /:namespace/:repo_path/insights/contributors?ref=
  def contributors
    @ref = params[:ref].presence || @repo.default_branch
    all = @service.contributors(@ref)
    @contributors_total = all.size
    @contributors = Kaminari.paginate_array(all).page(page_param).per(PAGE_SIZE_XL)
    @commit_users_by_email = User.where(email: @contributors.pluck(:email).uniq).index_by(&:email)
  end

  # GET /:namespace/:repo_path/insights/activity
  def activity
    @contributions = @service.contributions
  end

  # GET /:namespace/:repo_path/insights/languages
  def languages
    @languages = @service.languages
  end

  # GET /:namespace/:repo_path/insights/size — the size on disk is a stored
  # reference value (RepoSizeStats), counted weekly and on demand; the page
  # is every reader's, the recount Repo Admin's
  def size; end

  # POST /:namespace/:repo_path/insights/size/recount
  def recount_size
    result = Repos::RecountSizeService.new(@repo, current_user).call
    if result.success?
      flash[:notice] = t('repos.insights.size.recounted', size: helpers.repo_size_text(@repo))
    else
      flash[:alert] = result.message
    end
    redirect_to repo_insights_size_path(params[:namespace], params[:repo_path])
  end

  private

  def load_service
    @service = Repos::InsightsService.new(@repo, current_user)
  end
end
