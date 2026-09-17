# frozen_string_literal: true

module Sprints
  class ReopenService < Service::TeamBase
    def call
      sprint = team.sprints.find(params[:id])
      return error('You do not have permission to update this sprint', http_status: 403) unless can?(current_user, :update_sprint, team)
      return error(I18n.t('sprints.errors.invalid_transition'), http_status: 422) unless sprint.may_reopen?
      return error(I18n.t('sprints.errors.active_sprint_exists'), http_status: 422) if team.sprints.active.exists?

      return error(sprint.errors.full_messages.to_sentence) unless sprint.reopen!

      success(payload: { sprint: }, message: I18n.t('sprints.messages.reopened'))
    rescue ActiveRecord::RecordNotFound
      error('Sprint not found', http_status: 404)
    rescue ActiveRecord::RecordInvalid => e
      error(e.record.errors.full_messages.to_sentence)
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to update this sprint', http_status: 403)
    end
  end
end
