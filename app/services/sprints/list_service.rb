# frozen_string_literal: true

module Sprints
  class ListService < Service::TeamBase
    include Pageable

    def call
      return error('You do not have permission to view sprints', http_status: 403) unless can?(current_user, :read_sprint, team)

      can_create = can?(current_user, :create_sprint, team)
      success(payload: {
        new_sprint: can_create ? Sprint.build_default(team) : nil,
        active_sprint: team.sprints.active.first,
        planned_sprints: team.sprints.planned.order(Arel.sql('start_date ASC NULLS LAST'), created_at: :asc),
        completed_sprints: team.sprints.completed.order(completed_at: :desc, created_at: :desc)
                               .page(page).per(per_page),
        can_create:,
        can_update: can?(current_user, :update_sprint, team),
        can_destroy: can?(current_user, :destroy_sprint, team)
      })
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to view sprints', http_status: 403)
    end
  end
end
