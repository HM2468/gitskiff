# frozen_string_literal: true

class TeamHomeController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'home' }

  # GET /:team/home
  def index
    @dashboard = Teams::DashboardService.new(current_user, @team, zone: viewer_time_zone).call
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
