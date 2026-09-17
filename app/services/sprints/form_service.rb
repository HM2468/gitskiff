# frozen_string_literal: true

module Sprints
  class FormService < Service::TeamBase
    def call
      sprint = params[:id].present? ? team.sprints.find(params[:id]) : build_sprint
      action = sprint.persisted? ? :update_sprint : :create_sprint
      return error('You do not have permission to manage this sprint', http_status: 403) unless can?(current_user, action, team)

      success(payload: { sprint: })
    rescue ActiveRecord::RecordNotFound
      error('Sprint not found', http_status: 404)
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to manage this sprint', http_status: 403)
    end

    private

    def build_sprint
      Sprint.build_default(team)
    end
  end
end
