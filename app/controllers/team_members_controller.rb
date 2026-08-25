# frozen_string_literal: true

class TeamMembersController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_member!
  before_action { @sidebar_tab = 'members' }

  def index
    @sub = params[:sub].presence || 'all'
    @members = @team.all_team_members.includes(:user, :team_role).order(updated_at: :desc)
  end

  private

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) ||
            Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_member!
    return if @team.member(current_user)&.active? || current_user&.super_admin?
    render_403
  end
end
