# frozen_string_literal: true

class TeamTicketsController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_member!
  before_action { @sidebar_tab = 'tickets' }

  # GET /:namespace/dashboard/tickets
  def index
    @sub = params[:sub].presence || 'all'
    @tickets = Tickets::DashboardListService.new(@team, current_user, params).call
    @ticket_state_counts = @tickets.unscope(:order).joins(:ticket_state).group('ticket_states.phase').count
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end

  # GET /:namespace/tickets/new
  # Meta for the new/edit ticket dialog: types, the selected type's fields,
  # and team members for the people pickers.
  def new
    render json: Tickets::FormMetaService.new(@team, current_user).call(params[:field_set_id])
  end

  # POST /:namespace/tickets
  def create
    resp = Tickets::CreateService.new(@team, current_user, {
      ticket: params[:ticket]&.permit(:title, :description, :field_set_id, :state_id,
                                      :priority_id, :assignee_id, :parent_id, :repo_id,
                                      collaborator_ids: []),
      ticket_field_values: field_value_params,
      validate_values: true
    }).call

    if resp.success?
      ticket = resp.payload[:ticket]
      render json: { message: I18n.t('tickets.form.created'), ticket: { id: ticket.id, ident: ticket.ident, title: ticket.title } }
    else
      render json: { error: resp.message }, status: resp.http_status || 422
    end
  end

  # DELETE /:namespace/tickets/:id
  def destroy
    resp = Tickets::DestroyService.new(@team, current_user, { id: params[:id] }).call
    team_path = @team.complete_path.presence || @team.path

    if resp.success?
      redirect_to team_dashboard_tickets_path(team_path), notice: resp.message
    else
      redirect_to team_dashboard_tickets_path(team_path), alert: resp.message
    end
  end

  private

  # Converts the form's `ticket_field_values[<field_id>]` hash into the
  # [{ field_id:, value: }] array the service layer expects. Field membership
  # and value types are validated by Tickets::CreateService, so raw access is
  # safe here.
  def field_value_params
    raw = params[:ticket_field_values]
    return [] unless raw.respond_to?(:to_unsafe_h)

    raw.to_unsafe_h.filter_map do |field_id, value|
      next if value.blank?

      { field_id: field_id.to_i, value: value }
    end
  end

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_member!
    return if @team.member(current_user)&.active? || current_user&.super_admin?
    render_403
  end
end
