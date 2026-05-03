class RepoResourceController < ApplicationController
  layout 'repo'

  before_action :load_repo
  before_action :load_repository
  after_action  :release_resource
  before_action :check_block
  before_action :check_content_review
  before_action :set_repo_nav_counts

  def check_block
    return unless @repo.present? && @repo.block? && !current_user.try(:is_admin?)
    if !can?(current_user, :is_team_member, @repo)
      render_403
    else
      render_blocked_repo
    end
  end

  def release_resource
    @repo&.close_repo
  end

  protected

  def load_repo
    id = if params[:owner].present? && !params[:repo_path].to_s.include?('/')
           "#{params[:owner]}/#{params[:repo_path]}"
         else
           params[:repo_path] || "#{params[:owner]}/#{params[:repo_path_segment]}"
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

  def render_blocked_repo
    render plain: 'This repository has been blocked.', status: :forbidden
  end

  def can_push_to_branch?(branch_name)
    protected_branch = @repo.fetch_protected_branch_by_name(branch_name)
    branch_type = protected_branch.try(:branch_type) || ProtectedBranch::PB_TYPE_ALL

    if protected_branch.present?
      branch_type = protected_branch.try(:branch_type)
      return false if branch_type == ProtectedBranch::PB_TYPE_READONLY
      if branch_type == ProtectedBranch::PB_TYPE_PROTECTED
        return false unless protected_branch.try(:really_protected_allow_push?, current_user)
      end
    end
    @repo.match_branch_rule?(current_user, branch_name) && can?(current_user, :push_code, @repo)
  end

  def authorize_admin_repo!
    render_403 unless can?(current_user, :setting, @repo)
  end

  def set_repo_nav_counts
    return unless @repo
    @repo_open_tickets_count      = @repo.tickets.not_finished.count
    @repo_open_pull_requests_count = @repo.pull_requests.opened.count
  end
end
