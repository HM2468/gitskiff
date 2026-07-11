# frozen_string_literal: true

class TeamMembersController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_member!

  def index
    # Team members list
    @members = @team.members.active
                    .includes(:user)
                    .order(created_at: :desc)
                    .page(params[:page])
                    .per(50)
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
