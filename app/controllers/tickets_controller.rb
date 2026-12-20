# frozen_string_literal: true

class TicketsController < ApplicationController
  # GET /tickets
  def index
    base_tickets = ::Tickets::ListService.new(current_user, { scope: 'cared-by-me', state: TicketState.phases[:not_started] })
                                         .exclude_private_repos
    state_counts = base_tickets.unscope(where: :state_id)
                               .unscope(:offset, :order)
                               .joins(:ticket_state)
                               .group('ticket_states.phase')
                               .count
    tickets      = base_tickets.includes(:author, :ticket_state, :assignee).reorder('tickets.updated_at desc').page(page_param).per(per_page_param)
    render json: {
      items:        TicketSerializer.new(tickets).as_json.map(&:deep_stringify_keys),
      not_started_count: state_counts[TicketState.phases[:not_started]].to_i,
      resolved_count:    state_counts[TicketState.phases[:resolved]].to_i
    }
  end
end
