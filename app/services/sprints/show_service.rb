# frozen_string_literal: true

module Sprints
  class ShowService < Service::TeamBase
    def call
      return error('You do not have permission to view sprints', http_status: 403) unless can?(current_user, :read_sprint, team)

      sprint = team.sprints.find(params[:id])
      tickets = sprint.tickets.active.includes(:ticket_type, :ticket_state, :repo)
                      .order(updated_at: :desc).page(params[:page].presence || 1).per(20)
      success(payload: {
        sprint:,
        tickets:,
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
