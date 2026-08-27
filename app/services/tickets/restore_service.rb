# frozen_string_literal: true

module Tickets
  # Restores one ticket out of the team recycle bin, enforcing tree
  # consistency so a restored ticket never ends up detached from (or
  # orphaned relative to) its hierarchy:
  #
  #   - A non-top-level ticket (parent_id != 0) can only be restored if
  #     every ancestor up to the root still exists. A missing ancestor
  #     (hard-deleted) blocks the restore entirely.
  #   - Restoring a ticket also restores every ancestor still sitting in
  #     the recycle bin (root-first), and every descendant at any depth
  #     still sitting in the recycle bin — so the whole reachable subtree
  #     comes back active together, never half in/half out.
  class RestoreService < Service::TeamBase
    def call
      ticket = team.tickets.deleted.find(params[:id])

      unless can?(current_user, :destroy, ticket)
        return error('You do not have permission to restore this ticket', http_status: 403)
      end

      ancestor_ids = ticket.ancestor_ids

      ActiveRecord::Base.transaction do
        # Root-first: `ancestor_ids` is closest-parent-first, so reverse it
        # to restore the top of the tree before the tickets beneath it.
        restore_ids = ancestor_ids.reverse + [ ticket.id ] + ticket.descendant_ids
        team.tickets.deleted.where(id: restore_ids).update_all(deleted_at: nil)
      end

      ticket.reload
      success(message: 'Ticket has been restored', payload: { ticket: ticket })
    rescue ActiveRecord::RecordNotFound
      error('Ticket not found', http_status: 404)
    rescue TicketTree::MissingAncestorError
      error('Cannot restore: the parent ticket no longer exists', http_status: 422)
    end
  end
end
