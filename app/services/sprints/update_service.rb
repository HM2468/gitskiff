# frozen_string_literal: true

module Sprints
  class UpdateService < Service::TeamBase
    ATTRIBUTES = Sprints::CreateService::ATTRIBUTES

    def call
      sprint = team.sprints.find(params[:id])
      return error('You do not have permission to update this sprint', http_status: 403) unless can?(current_user, :update_sprint, team)

      sprint.assign_attributes(sprint_params)
      apply_status_timestamps(sprint)
      sprint.save!
      success(payload: { sprint: }, message: I18n.t('sprints.messages.updated'))
    rescue ActiveRecord::RecordNotFound
      error('Sprint not found', http_status: 404)
    rescue ActiveRecord::RecordInvalid => e
      error(e.record.errors.full_messages.to_sentence)
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to update this sprint', http_status: 403)
    end

    private

    def sprint_params
      (params[:sprint] || {}).slice(*ATTRIBUTES)
    end

    def apply_status_timestamps(sprint)
      return unless sprint.will_save_change_to_status?

      sprint.started_at ||= Time.current if sprint.status == 'active'
      sprint.completed_at ||= Time.current if sprint.status == 'completed'
      sprint.completed_at = nil unless sprint.status == 'completed'
    end
  end
end
