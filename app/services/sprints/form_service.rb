# frozen_string_literal: true

module Sprints
  class FormService < Service::TeamBase
    # Builds the new-sprint form only — editing happens inline on the show
    # page, so there is no id lookup anymore.
    def call
      sprint = build_sprint
      return error('You do not have permission to manage this sprint', http_status: 403) unless can?(current_user, :create_sprint, team)

      success(payload: { sprint: })
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to manage this sprint', http_status: 403)
    end

    private

    def build_sprint
      Sprint.build_default(team)
    end
  end
end
