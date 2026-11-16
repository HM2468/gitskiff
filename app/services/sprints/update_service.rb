# frozen_string_literal: true

module Sprints
  class UpdateService < Service::TeamBase
    ATTRIBUTES = Sprints::CreateService::ATTRIBUTES

    def call
      sprint = team.sprints.find(params[:id])
      return error('You do not have permission to update this sprint', http_status: 403) unless can?(current_user, :update_sprint, team)

      ActiveRecord::Base.transaction do
        sprint.assign_attributes(sprint_params)
        sprint.save!
        # A new end date re-syncs every sprint ticket's managed due date;
        # clearing it leaves due dates untouched (the lock lifts by itself).
        sprint.sync_ticket_deadlines! if sprint.saved_change_to_end_date? && sprint.end_date.present?
      end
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
  end
end
