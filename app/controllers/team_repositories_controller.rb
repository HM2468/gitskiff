# frozen_string_literal: true

class TeamRepositoriesController < ApplicationController
  include TeamScoped

  before_action { @sidebar_tab = 'repos' }

  def index
    service = Repos::ListService.new(current_user, @team, params)
    @repos = service.call
    @push_sparklines = AccessLog.push_sparklines(@repos.map(&:id))
    # The list's My role column and filter: the viewer's effective level per repository
    @repo_roles  = service.repo_roles
    @role_counts = @repo_roles.values.tally
    @repo_overview = Repos::OverviewService.new(service.base_scope).call
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end
end
