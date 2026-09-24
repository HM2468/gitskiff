# frozen_string_literal: true

class TeamRepositoriesController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'repos' }

  def index
    @sub = params[:sub].presence || 'all'
    policy_scope = TeamPolicy::Scope.new(current_user, @team)
    @repos = policy_scope.resolve_repos.includes(:namespace).order(updated_at: :desc)
                         .page(page_param).per(per_page_param(default: PAGE_SIZE_XL))
    @push_sparklines = AccessLog.push_sparklines(@repos.map(&:id))
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end
end
