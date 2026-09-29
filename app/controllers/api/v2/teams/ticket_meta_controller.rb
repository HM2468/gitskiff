# frozen_string_literal: true

# Read-only team ticket configuration. Types, fields, states, priorities and
# labels are managed in the Web team settings.
class Api::V2::Teams::TicketMetaController < Api::V2::BaseController
  include Api::V2::TeamScoped

  requires_scope 'ticket:read'

  # GET /api/v2/teams/:team_namespace/ticket_types
  def ticket_types
    types = TicketType.for_team(@team).where(visible: true).includes(:ticket_fields)
    render_resource(types, as: :ticket_type, with_traits: :with_fields)
  end

  # GET /api/v2/teams/:team_namespace/ticket_states
  # Each ticket type binds its own state set, so states cover every set a
  # type of the team uses plus the team's active sets (or one type's set)
  def ticket_states
    types = TicketType.for_team(@team)
    if params[:ticket_type_id].present?
      type = types.find_by(id: params[:ticket_type_id])
      return validation_failed('ticket_type_id is not a ticket type of the team', { ticket_type_id: [ 'is invalid' ] }) unless type

      set_ids = [ type.ticket_state_set_id ]
    else
      set_ids = @team.active_state_sets.ids | types.pluck(:ticket_state_set_id)
    end
    states = TicketState.where(ticket_state_set_id: set_ids).includes(:ticket_state_set).order(:ticket_state_set_id, :serial)
    render_resource(states, as: :ticket_state)
  end

  # GET /api/v2/teams/:team_namespace/ticket_priorities
  def ticket_priorities
    render_resource(@team.effective_priorities.includes(:ticket_priority_set), as: :ticket_priority)
  end

  # GET /api/v2/teams/:team_namespace/labels
  def labels
    render_collection(@team.labels.order(:serial, :id), as: :label)
  end
end
