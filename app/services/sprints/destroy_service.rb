# frozen_string_literal: true

module Sprints
  class DestroyService < Service::TeamBase
    def call
      sprint = team.sprints.find(params[:id])
      return error('You do not have permission to delete this sprint', http_status: 403) unless can?(current_user, :destroy_sprint, team)

      sprint.destroy!
      success(payload: { sprint: }, message: I18n.t('sprints.messages.destroyed'))
    rescue ActiveRecord::RecordNotFound
      error('Sprint not found', http_status: 404)
    rescue ActiveRecord::RecordNotDestroyed => e
      error(e.record.errors.full_messages.to_sentence)
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to delete this sprint', http_status: 403)
    end
  end
end
