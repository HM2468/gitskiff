class RepoResourceController < ApplicationController
  layout 'repo'

  before_action :load_repo
  before_action :load_repository
  after_action  :release_resource
  before_action :check_content_review
  before_action :set_repo_nav_counts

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

    unless @repo.visibility_public? || can?(current_user, :read, @repo)
      logged_in? ? render_403 : login_required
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
    @repo_open_tickets_count      = @repo.issues.not_finished.count
    @repo_open_pull_requests_count = @repo.pull_requests.opened.count
  end
end
