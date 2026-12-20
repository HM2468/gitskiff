# frozen_string_literal: true

module Tickets
  class ChangePhaseService < Service::TeamBase
    def call
      return failure(:forbidden, 403) unless can?(current_user, :read_sprint, team)

      ticket = TeamPolicy::Scope.new(current_user, team).resolve_tickets.find(params[:id])
      ticket.with_lock do
        unless ticket.sprint_id && ticket.sprint_id.to_s == params[:sprint_id].to_s &&
               team.sprints.active.exists?(id: ticket.sprint_id)
          next failure(:not_found, 404)
        end
        next failure(:forbidden, 403) unless can?(current_user, :update_main, ticket)
        next failure(:conflict, 409) unless ticket.state_id.to_s == params[:state_id].to_s

        phase = params[:phase].to_s
        next failure(:invalid_phase, 422) unless TicketAttributes::STATE_PHASES.include?(phase)
        # Already in that phase, in any of its states: a drop never re-points
        # the ticket to the phase's default state
        next success(payload: { ticket: }) if ticket.phase == phase

        # A phase move lands on the phase's default state (the first state
        # mapped to it); the phase itself is the state's (Ticket#phase), so
        # switching the state is the whole move
        target = ticket.ticket_type&.entry_state(phase)
        next failure(:invalid_phase, 422) unless target
        # Only resolving with unfinished children asks first: they are
        # resolved with the ticket, so the board confirms with their count
        children = phase == TicketState.phases[:resolved] ? ticket.descendants.not_finished.ids : []
        if children.any?
          next failure(:conflict, 409) unless params[:confirmed] == true &&
                                             children.size == params[:confirmed_children].to_i
        end

        from_phase = ticket.phase
        result = UpdateService.new(team, current_user, id: ticket.id, ticket: { state_id: target.id }).call
        if result.success?
          result.payload[:resolved_child_ids] = children
          # The phase the ticket left, for the board's confirmation flash
          result.payload[:from_phase] = from_phase
        end
        result
      end
    rescue ActiveRecord::RecordNotFound
      failure(:not_found, 404)
    end

    private

    def failure(key, status)
      error(I18n.t("teams.dashboard.sprint_tickets.phase_move.#{key}"), http_status: status)
    end
  end
end
