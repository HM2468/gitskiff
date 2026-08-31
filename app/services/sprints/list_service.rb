# frozen_string_literal: true

module Sprints
  class ListService < Service::TeamBase
    def call
      return error('You do not have permission to view sprints', http_status: 403) unless can?(current_user, :read_sprint, team)

      sprints = filter(team.sprints).order(start_date: :desc, created_at: :desc)
                                    .page(params[:page].presence || 1).per(20)
      success(payload: {
        sprints:,
        can_create: can?(current_user, :create_sprint, team)
      })
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to view sprints', http_status: 403)
    end

    private

    def filter(scope)
      case params[:sub].presence || 'active'
      when 'planned' then scope.planned
      when 'completed' then scope.completed
      else scope.active
      end
    end
  end
end
