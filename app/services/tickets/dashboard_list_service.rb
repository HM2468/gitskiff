# frozen_string_literal: true

module Tickets
  # Tickets list for the team dashboard, scoped by the sidebar sub-filter
  # (All / My Tickets / Assigned to Me / Created by Me / Recycle Bin).
  #
  # Search / sort / pagination are not implemented yet — #call currently
  # returns the scoped-but-unpaginated relation. Add them as private steps
  # below (mirroring Tickets::ListService's filter/sort_for_team pattern)
  # once the dashboard UI needs them; call() is the single seam the
  # controller depends on, so callers won't need to change.
  class DashboardListService < Service::TeamBase
    SUB_SCOPES = %w[all my_tickets assigned created recycle_bin].freeze
    INCLUDES = [
      :ticket_state, :repo, :assignee, :collaborators,
      ticket_type: [ :ticket_priorities, :ticket_states ]
    ].freeze

    # params[:sub] - one of SUB_SCOPES, defaults to 'all'
    # Only the 'all' sub-filter shows the tree (top-level tickets, with
    # sub-tickets fetched on demand by Tickets::ChildrenListService when a
    # row is expanded). Every other sub-filter (My Tickets, Assigned to Me,
    # Created by Me, Recycle Bin) can match a child ticket without matching
    # its parent — e.g. a ticket assigned to me whose parent isn't — so the
    # tree structure would be broken there; those render as a flat list of
    # whatever matched, parent_id included or not.
    def call
      tickets = scoped_by_sub
      tickets = tickets.where(parent_id: 0) if sub == 'all'
      tickets = tickets.includes(*INCLUDES)
      # tickets = search(tickets)   # TODO: params[:search] free-text filter
      # tickets = sort(tickets)     # TODO: params[:sort] / params[:direction]
      # tickets = paginate(tickets) # TODO: params[:page] / params[:per_page]
      tickets
    end

    private

    def sub
      SUB_SCOPES.include?(params[:sub].to_s) ? params[:sub].to_s : 'all'
    end

    # Permission-filtered base scope, shared by every sub-filter below.
    def base_scope
      TeamPolicy::Scope.new(current_user, team).resolve_tickets
    end

    def scoped_by_sub
      case sub
      when 'recycle_bin' then team.tickets.deleted.order(deleted_at: :desc)
      when 'my_tickets'  then base_scope.cared(current_user).order(updated_at: :desc)
      when 'assigned'    then base_scope.assigned(current_user).order(updated_at: :desc)
      when 'created'     then base_scope.authored(current_user).order(updated_at: :desc)
      else                    base_scope.order(updated_at: :desc)
      end
    end
  end
end
