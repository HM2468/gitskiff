# frozen_string_literal: true

class TeamSettingsController < ApplicationController
  before_action :find_team
  before_action :authorize_team_admin!, except: %i[danger_zone transfer destroy_team]
  before_action :authorize_danger_zone!, only: %i[danger_zone transfer destroy_team]
  before_action { @sidebar_tab = 'settings' }

  def general
    @sub = 'general'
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

  # Posted by the avatar editor of the general settings page
  # (shared/_avatar_editor): a turbo stream redraws the editor, the mid bar's
  # avatar and the header; an HTML request gets a redirect.
  def upload_avatar
    if params[:file].present? && @team.upload_avatar(params[:file])
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: [
            turbo_stream.replace(
              'settings-avatar-editor',
              partial: 'shared/avatar_editor',
              locals: { subject: @team, upload_url: team_settings_upload_avatar_path(params[:namespace]) }
            ),
            turbo_stream.update('gs-midbar-avatar', partial: 'shared/avatar', locals: { subject: @team, size: :xl }),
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
      # A refused file says why (Avatarizable); anything else is the generic failure
      redirect_to team_settings_path(params[:namespace]),
                  alert: @team.errors.full_messages_for(:avatar).first || t('teams.settings.avatar_failed')
    end
  end

  def danger_zone
    @sub = 'danger_zone'
    @blockers = Teams::DestroyService.blockers(@team)
    @owner_candidates = @team.all_team_members.where(active: true).where.not(user_id: @team.owner_id)
                             .includes(:user).filter_map { |m| m.user if m.user&.active? }
                             .map { |user| lean_user(user) }
  end

  def transfer
    return danger_zone_redirect(alert: t('teams.settings.danger.name_mismatch')) unless confirmed_path?

    new_owner = User.find_by(id: params[:owner_id].to_s.split(',').first)
    result = Teams::TransferService.new(@team, current_user, new_owner).call
    return danger_zone_redirect(alert: result.message) unless result.success?

    Gitskiff::DangerOperationLogger.info(
      "user #{current_user.id} transferred team #{@team.id} (#{@team.path}) to user #{new_owner.id}"
    )
    # The previous owner may no longer reach the danger zone
    redirect_to team_settings_path(params[:namespace]), notice: t('teams.settings.danger.transfer_success', name: new_owner.username)
  end

  def destroy_team
    return danger_zone_redirect(alert: t('teams.settings.danger.name_mismatch')) unless confirmed_path?

    team_id, team_path = @team.id, @team.path
    result = Teams::DestroyService.new(@team, current_user).call
    return danger_zone_redirect(alert: result.message) unless result.success?

    Gitskiff::DangerOperationLogger.info("user #{current_user.id} deleted team #{team_id} (#{team_path})")
    redirect_to dashboard_path_for, notice: t('teams.settings.danger.delete_success', name: team_path)
  end

  private

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  # Every action here edits basic info (the general scope). The settings
  # tab lands on #general, so a user without that bit is sent to the first
  # settings scope they may manage instead of a 403.
  def authorize_team_admin!
    return if @team.setting_scope_allowed?(current_user, :general)

    fallback = action_name == 'general' && (@team.setting_scopes_for(current_user) - %i[general]).first
    fallback_path = fallback && helpers.team_setting_scope_path(@team, fallback)
    fallback_path ? redirect_to(fallback_path) : render_403
  end

  # Owner or super admin only; a role's general setting bit is not enough
  def authorize_danger_zone!
    render_403 unless @team.danger_zone_allowed?(current_user)
  end

  # The user typed the team path into the confirm dialog
  def confirmed_path?
    params[:confirm_name].to_s == @team.path
  end

  def danger_zone_redirect(**flash_options)
    redirect_to team_settings_danger_zone_path(params[:namespace]), **flash_options
  end

  def lean_user(user)
    display_name = user.name.presence || user.username
    { id: user.id, name: display_name, avatar_url: user.avatar_url }
  end

  def team_params
    params.permit(:name, :description)
  end
end
