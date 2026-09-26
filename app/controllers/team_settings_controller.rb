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

  # initial_branch has its own bit; every other action edits basic info.
  # The settings tab lands on #general, so a user without that bit is sent
  # to the first settings scope they may manage instead of a 403.
  def authorize_team_admin!
    scope = action_name == 'initial_branch' ? :initial_branch : :general
    return if @team.setting_scope_allowed?(current_user, scope)

    # :role has no page of its own yet (it lands on #general), so skip it.
    fallback = action_name == 'general' && (@team.setting_scopes_for(current_user) - %i[general role]).first
    fallback_path = fallback && helpers.team_setting_scope_path(@team, fallback)
    fallback_path ? redirect_to(fallback_path) : render_403
  end

  def team_params
    params.permit(:name, :description)
  end
end
