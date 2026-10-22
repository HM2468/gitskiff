class RepoResourceController < ApplicationController
  layout 'repo'

  before_action :load_repo
  before_action :load_repository
  after_action  :release_resource
  before_action :check_content_review
  before_action :set_repo_nav_counts
  after_action  :record_web_view, if: -> { request.get? }

  def release_resource
    @repo&.close_repo
  end

  protected

  def load_repo
    id = if params[:namespace].present? && !params[:repo_path].to_s.include?('/')
           "#{params[:namespace]}/#{params[:repo_path]}"
         else
           params[:repo_path] || "#{params[:namespace]}/#{params[:repo_path_segment]}"
         end
    @repo = Repo.find_with_namespace(id.to_s.delete_suffix('.git'))

    unless @repo
      render_404 and return
    end

    canonical_path = @repo.path_with_namespace
    if requested_path = id.to_s.delete_suffix('.git').presence
      unless requested_path == canonical_path
        suffix = request.path.delete_prefix("/#{requested_path}")
        location = "/#{canonical_path}#{suffix}"
        location = "#{location}?#{request.query_string}" if request.query_string.present?
        redirect_to location, status: :moved_permanently
        return
      end
    end

    # 404, not 403: a private repo's existence is not revealed to non-members
    unless @repo.visibility_public? || can?(current_user, :read, @repo)
      logged_in? ? render_404 : login_required
      nil
    end
  end

  def load_repository
    @repository = @repo&.repository
  end

  def check_content_review
    return unless @repo
    return if @repo.visibility_public?
    return if logged_in?
    render_403
  end

  def can_push_to_branch?(branch_name)
    @repo.allow_push?(current_user, branch_name)
  end

  def authorize_admin_repo!
    render_403 unless can?(current_user, :setting, @repo)
  end

  def set_repo_nav_counts
    return unless @repo
    @repo_open_tickets_count      = @repo.issues.active.not_finished.count
    @repo_open_pull_requests_count = @repo.pull_requests.opened.count
  end

  # Daily-UV repo visit metric: one row per user per repo per day (enforced
  # by the unique index on access_logs). The cache gate here keeps repeat
  # visits within the day from even enqueuing the job.
  def record_web_view
    return unless @repo && current_user && response.successful?

    today = Date.current
    cache_key = "web_view:#{@repo.id}-#{current_user.id}-#{today}"
    Rails.cache.fetch(cache_key, expires_in: 1.day) do
      AccessLog.create_access_async(@repo, current_user, 'web_view')
      true
    end
  end
end
