# frozen_string_literal: true

module Tickets
  class DestroyService < Service::TeamBase
    include PersonalRepoSupport

    # Default: soft delete (moves the ticket to the team recycle bin).
    # params[:hard] == true: permanently destroy, but only tickets already in
    # the recycle bin (hard-deleting an active ticket is RecycleBinService's job).
    # params[:skip_recycle_bin] == true: hard delete even an active ticket
    # (repo issues have no recycle bin).
    def call
      ticket = ticket_scope.find(params[:id])

      unless can?(current_user, :destroy, ticket)
        return error('You do not have permission to delete this ticket', http_status: 403)
      end

      ticket.updated_by = current_user

      if hard_delete?(ticket)
        # Hard delete cascades via `has_many :children, dependent: :destroy`.
        ticket.destroy
      else
        soft_delete_with_descendants(ticket)
      end

      Events::Factory.destroy_ticket(ticket)

      success(message: 'Ticket has been successfully deleted', payload: { ticket: })
    rescue ActiveRecord::RecordNotFound
      error('Ticket not found', http_status: 404)
    rescue ActiveRecord::RecordNotDestroyed => e
      error(e.record.errors.full_messages.to_sentence.presence || 'Failed to delete ticket')
    end

    private

    def hard_delete?(ticket)
      params[:hard].to_s == 'true' && (ticket.in_recycle_bin? || params[:skip_recycle_bin].to_s == 'true')
    end

    # Soft delete has no destroy callback to ride along on, so descendants
    # (at every depth, not just direct children) are moved to the recycle
    # bin alongside the ticket in the same transaction — otherwise a
    # sub-ticket would keep showing as active while its parent is gone.
    def soft_delete_with_descendants(ticket)
      ActiveRecord::Base.transaction do
        ticket.soft_delete!(current_user.id)
        descendant_ids = ticket.descendant_ids
        next if descendant_ids.blank?

        Ticket.where(id: descendant_ids).update_all(deleted_at: Time.current, updated_by_id: current_user.id)
      end
    end
  end
end
