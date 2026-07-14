# frozen_string_literal: true

class TeamSettingsController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_admin!
  before_action { @sidebar_tab = 'settings' }

  def general
    @sub = 'general'
  end

  def initial_branch
    @sub = 'initial_branch'
    @namespace = @team.namespace
  end

  def update
    if @team.update(team_params)
      flash[:notice] = t('teams.settings.updated')
    else
      flash[:alert] = @team.errors.full_messages.to_sentence
    end
    redirect_to team_settings_path(params[:namespace])
  end

  def update_path
    new_path = params[:path].to_s.strip
    if @team.update(path: new_path, complete_path: new_path)
      flash[:notice] = t('teams.settings.path_updated')
      redirect_to team_settings_path(new_path)
    else
      flash[:alert] = @team.errors.full_messages.to_sentence
      redirect_to team_settings_path(params[:namespace])
    end
  end

  def upload_avatar
    if params[:file].present? && @team.upload_avatar(params[:file])
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: [
            turbo_stream.replace(
              'team-mid-bar-avatar',
              partial: 'shared/team_mid_bar_avatar',
              locals: { team: @team, show_avatar_upload: true }
            ),
            turbo_stream.replace(
              'header-namespace-avatar',
              partial: 'layouts/header_namespace_avatar',
              locals: { subject: @team }
            )
          ]
        end
        format.html { redirect_to team_settings_path(params[:namespace]), notice: t('teams.settings.avatar_updated') }
      end
    else
      redirect_to team_settings_path(params[:namespace]), alert: t('teams.settings.avatar_failed')
    end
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

  def team_params
    params.permit(:name, :description)
  end
end
