# frozen_string_literal: true

module Sprints
  class ShowService < Service::TeamBase
    include Pageable

    def call
      return error('You do not have permission to view sprints', http_status: 403) unless can?(current_user, :read_sprint, team)

      sprint = team.sprints.find(params[:id])
      tickets = sprint.tickets.active.includes(:ticket_type, :ticket_state, :repo)
                      .order(updated_at: :desc).page(page).per(per_page)
      success(payload: {
        sprint:,
        tickets:,
        # { phase => active-ticket count }, the same breakdown the list-page
        # sprint cards render
        phase_counts: Ticket.active.where(sprint_id: sprint.id).joins(:ticket_state)
                            .group('ticket_states.phase').count,
        planned_sprints: team.sprints.planned.where.not(id: sprint.id)
                             .order(Arel.sql('start_date ASC NULLS LAST'), created_at: :asc),
        can_update: can?(current_user, :update_sprint, team),
        can_destroy: can?(current_user, :destroy_sprint, team)
      })
    rescue ActiveRecord::RecordNotFound
      error('Sprint not found', http_status: 404)
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to view sprints', http_status: 403)
    end
  end
end
