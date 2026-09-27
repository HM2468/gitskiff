# frozen_string_literal: true

# Read-only team ticket configuration. Types, fields, states, priorities and
# labels are managed in the Web team settings.
class Api::V2::Teams::TicketMetaController < Api::V2::BaseController
  include Api::V2::TeamScoped

  requires_scope 'ticket:read'

  # GET /api/v2/teams/:team/ticket_types
  def ticket_types
    types = TicketType.for_team(@team).where(visible: true).includes(:ticket_fields)
    render_resource(types, as: :ticket_type, with_traits: :with_fields)
  end

  # GET /api/v2/teams/:team/ticket_states
  def ticket_states
    render_resource(@team.effective_states.includes(:ticket_state_set), as: :ticket_state)
  end

  # GET /api/v2/teams/:team/ticket_priorities
  def ticket_priorities
    render_resource(@team.effective_priorities.includes(:ticket_priority_set), as: :ticket_priority)
  end

  # GET /api/v2/teams/:team/labels
  def labels
    render_collection(@team.labels.order(:serial, :id), as: :label)
  end
end
