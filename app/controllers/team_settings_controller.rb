# frozen_string_literal: true

class TeamSettingsController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_admin!
  before_action { @sidebar_tab = 'settings' }

  def general
  end

  private

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_admin!
    member = @team.member(current_user)
    return if member&.active? && TeamRole::ADMIN_IDENTS.include?(member.team_role&.ident)
    return if current_user&.super_admin?
    render_403
  end
end
