# frozen_string_literal: true

module Tickets
  class ShowService < Service::TeamBase
    def call
      ticket = team.tickets.active.find(params[:id])

      unless can?(current_user, :read, ticket)
        return error('You do not have permission to view this ticket', http_status: 403)
      end

      preload_associations(ticket)

      success(payload: { ticket: ticket, field_values: ticket.ticket_field_values })
    rescue ActiveRecord::RecordNotFound
      error('Ticket not found', http_status: 404)
    end

    private

    def preload_associations(ticket)
      ActiveRecord::Associations::Preloader.new(
        records: [ ticket ],
        associations: [
          :author, :assignee, :updated_by, :labels, :collaborators, :operate_logs,
          :ticket_state, :ticket_field_values,
          ticket_field_set: :ticket_fields
        ]
      ).call
    end
  end
end
