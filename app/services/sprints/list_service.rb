# frozen_string_literal: true

module Sprints
  class ListService < Service::TeamBase
    include Pageable

    SUB_SCOPES = %w[all active planned completed].freeze

    def call
      return error('You do not have permission to view sprints', http_status: 403) unless can?(current_user, :read_sprint, team)

      can_create = can?(current_user, :create_sprint, team)
      success(payload: {
        sprints: filtered_sprints,
        planned_sprints: team.sprints.planned.order(Arel.sql('start_date ASC NULLS LAST'), created_at: :asc),
        new_sprint: can_create ? Sprint.build_default(team) : nil,
        can_create:,
        can_update: can?(current_user, :update_sprint, team),
        can_destroy: can?(current_user, :destroy_sprint, team)
      })
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to view sprints', http_status: 403)
    end

    private

    def sub
      SUB_SCOPES.include?(params[:sub].to_s) ? params[:sub].to_s : 'all'
    end

    # Flat list: active first, then planned (soonest first), then completed
    # (most recent first).
    def filtered_sprints
      scope = sub == 'all' ? team.sprints : team.sprints.where(status: sub)
      scope.order(Arel.sql(<<~SQL.squish)).page(page).per(per_page)
        CASE status WHEN 'active' THEN 0 WHEN 'planned' THEN 1 ELSE 2 END,
        CASE status WHEN 'completed' THEN NULL ELSE start_date END ASC NULLS LAST,
        completed_at DESC NULLS LAST, created_at DESC
      SQL
    end
  end
end
