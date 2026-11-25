# frozen_string_literal: true

class TicketStatesController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_admin!
  before_action { @sidebar_tab = 'settings' }

  def index
    payload = settings_service.index_payload
    @sub = payload[:sub]
    @preset_options = payload[:preset_options]
    @custom_preset_options = payload[:custom_preset_options]
    @custom_states = payload[:custom_states]
    @phases = payload[:phases]
  end

  def toggle
    settings_service.toggle!(params[:set_id])

    render json: { message: t('teams.settings.ticket_state.updated') }
  rescue ActiveRecord::RecordInvalid => e
    message = e.record.errors.full_messages.to_sentence.presence || t('teams.settings.ticket_state.save_failed')
    render json: { error: message }, status: :unprocessable_entity
  rescue ArgumentError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def create
    settings_service.create!

    respond_to do |format|
      format.html { redirect_to team_ticket_state_list_path(team_path), notice: t('teams.settings.ticket_state.created') }
      format.json do
        flash[:notice] = t('teams.settings.ticket_state.created')
        render json: { message: flash[:notice] }
      end
    end
  rescue TicketStates::SettingsService::RowError => e
    render_state_row_error(e)
  rescue ActiveRecord::RecordInvalid => e
    message = e.record.errors.full_messages.to_sentence.presence || t('teams.settings.ticket_state.save_failed')
    respond_to do |format|
      format.html { redirect_to team_ticket_state_list_path(team_path), alert: message }
      format.json { render json: { error: message }, status: :unprocessable_entity }
    end
  rescue ArgumentError => e
    respond_to do |format|
      format.html { redirect_to team_ticket_state_list_path(team_path), alert: e.message }
      format.json { render json: { error: e.message }, status: :unprocessable_entity }
    end
  end

  def update
    settings_service.update!(params[:set_id])

    respond_to do |format|
      format.html { redirect_to team_ticket_state_list_path(team_path), notice: t('teams.settings.ticket_state.updated') }
      format.json do
        flash[:notice] = t('teams.settings.ticket_state.updated')
        render json: { message: flash[:notice] }
      end
    end
  rescue TicketStates::SettingsService::RowError => e
    render_state_row_error(e)
  rescue ActiveRecord::InvalidForeignKey
    render_state_error(t('teams.settings.ticket_state.state_in_use'))
  rescue ActiveRecord::RecordInvalid => e
    render_state_error(e.record.errors.full_messages.to_sentence.presence || t('teams.settings.ticket_state.save_failed'))
  rescue ArgumentError => e
    render_state_error(e.message)
  end

  def destroy
    settings_service.destroy!(params[:set_id])

    redirect_to team_ticket_state_list_path(team_path), notice: t('teams.settings.ticket_state.deleted')
  rescue ActiveRecord::RecordNotDestroyed => e
    redirect_to team_ticket_state_list_path(team_path),
                alert: e.record.errors.full_messages.to_sentence.presence || t('teams.settings.ticket_state.save_failed')
  rescue ActiveRecord::InvalidForeignKey
    redirect_to team_ticket_state_list_path(team_path), alert: t('teams.settings.ticket_state.state_in_use')
  rescue ArgumentError => e
    redirect_to team_ticket_state_list_path(team_path), alert: e.message
  end

  private

  def render_state_row_error(error)
    render_state_error(error.message, row: error.row)
  end

  def render_state_error(message, row: nil)
    respond_to do |format|
      format.html { redirect_to team_ticket_state_list_path(team_path), alert: message }
      format.json { render json: { error: message, row: }, status: :unprocessable_entity }
    end
  end

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_admin!
    render_403 unless @team.setting_scope_allowed?(current_user, :ticket_state)
  end

  def settings_service
    TicketStates::SettingsService.new(@team, current_user, params)
  end

  def team_path
    @team.complete_path.presence || @team.path
  end
end
