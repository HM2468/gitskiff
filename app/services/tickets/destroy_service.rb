# frozen_string_literal: true

module Tickets
  class DestroyService < Service::TeamBase
    # Default: soft delete (moves the ticket to the team recycle bin).
    # params[:hard] == true: permanently destroy, but only tickets already in
    # the recycle bin (hard-deleting an active ticket is RecycleBinService's job).
    def call
      ticket = team.tickets.find(params[:id])

      unless can?(current_user, :destroy, ticket)
        return error('You do not have permission to delete this ticket', http_status: 403)
      end

      ticket.updated_by = current_user

      if hard_delete?(ticket)
        ticket.destroy
      else
        ticket.soft_delete!(current_user.id)
      end

      Events::Factory.destroy_ticket(ticket)

      success(message: 'Ticket has been successfully deleted', payload: { ticket: ticket })
    rescue ActiveRecord::RecordNotFound
      error('Ticket not found', http_status: 404)
    rescue ActiveRecord::RecordNotDestroyed => e
      error(e.record.errors.full_messages.to_sentence.presence || 'Failed to delete ticket')
    end

    private

    def hard_delete?(ticket)
      params[:hard].to_s == 'true' && ticket.in_recycle_bin?
    end
  end
end
