# frozen_string_literal: true

class TeamHomeController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'home' }

  # GET /:team/home
  def index
    dashboard = Teams::DashboardService.new(current_user, @team, zone: viewer_time_zone)
    @dashboard = dashboard.call
    @open_pr_count = dashboard.open_pull_requests.count unless turbo_frame_request?
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end

  def pull_requests
    dashboard = Teams::DashboardService.new(current_user, @team)
    open_requests = dashboard.open_pull_requests
    @open_pr_count = open_requests.count unless turbo_frame_request?
    @repositories = Repo.where(id: open_requests.select(:repo_id)).order(:name, :path)
    @authors = User.where(id: open_requests.select(:author_id)).order(:name, :username)
    @pr_filters = params.permit(:repo_id, :author_id).to_h.compact_blank
    @pull_requests = open_requests.where(@pr_filters)
                                  .includes(:author, :labels, :reviewer_users, repo: :namespace)
                                  .order(updated_at: :desc, id: :desc)
                                  .page(page_param).per(per_page_param)
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end

  # Pages opened before polling was removed still request this frame.
  def legacy_code_activity
    unless request.headers['Turbo-Frame'] == 'team_code_activity'
      return redirect_to team_home_path(@team.complete_path.presence || @team.path)
    end

    activity = Teams::DashboardService.new(current_user, @team, zone: viewer_time_zone).code_activity
    render partial: 'team_home/legacy_code_activity', locals: { activity: }
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end
end
