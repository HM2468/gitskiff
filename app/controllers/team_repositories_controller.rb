# frozen_string_literal: true

class TeamRepositoriesController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'repos' }

  def index
    service = Repos::ListService.new(current_user, @team, params)
    @repos = service.call
    @push_sparklines = AccessLog.push_sparklines(@repos.map(&:id))
    @repo_overview = Repos::OverviewService.new(service.base_scope).call
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end
end
