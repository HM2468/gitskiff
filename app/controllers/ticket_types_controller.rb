# frozen_string_literal: true

class TicketTypesController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_admin!
  before_action { @sidebar_tab = 'settings' }

  def index
    payload = settings_service.index_payload
    @sub = payload[:sub]
    @type_options = payload[:type_options]
  end

  def update
    settings_service.update!(params[:type_id])

    render json: { message: t('teams.settings.ticket_type.updated') }
  rescue ActiveRecord::RecordInvalid => e
    message = e.record.errors.full_messages.to_sentence.presence || t('teams.settings.ticket_type.save_failed')
    render json: { error: message }, status: :unprocessable_entity
  rescue ArgumentError => e
    render json: { error: e.message }, status: :unprocessable_entity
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

  def settings_service
    TicketTypes::SettingsService.new(@team, current_user, params)
  end
end
