# frozen_string_literal: true

class TeamRepositoriesController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_member!
  before_action { @sidebar_tab = 'repos' }

  def index
    @sub = params[:sub].presence || 'all'
    policy_scope = TeamPolicy::Scope.new(current_user, @team)
    @repos = policy_scope.resolve_repos.includes(:namespace).order(updated_at: :desc)
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end

  private

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_member!
    return if @team.member(current_user)&.active? || current_user&.super_admin?
    render_403
  end
end
