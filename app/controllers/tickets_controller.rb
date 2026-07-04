# frozen_string_literal: true

class TicketsController < ApplicationController
  before_action :authenticate_user!

  # GET /tickets
  def index
    base_tickets = ::Tickets::ListService.new(current_user, { scope: 'cared-by-me', state: 'open' })
                                         .exclude_private_repos
    state_counts = base_tickets.unscope(where: :state_id)
                               .unscope(:offset, :order)
                               .joins(:ticket_state)
                               .group('ticket_states.category')
                               .count
    tickets      = base_tickets.includes(:author, :ticket_state, :assignee).reorder('tickets.updated_at desc').page(page_param).per(per_page_param)
    render json: {
      items:        TicketSerializer.new(tickets).as_json.map(&:deep_stringify_keys),
      open_count:   state_counts['open'].to_i,
      closed_count: state_counts['closed'].to_i
    }
  end
end
