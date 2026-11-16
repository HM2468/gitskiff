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
end
