# frozen_string_literal: true

module Sprints
  class CreateService < Service::TeamBase
    ATTRIBUTES = %i[title description start_date end_date].freeze

    def call
      return error('You do not have permission to create sprints', http_status: 403) unless can?(current_user, :create_sprint, team)

      sprint = team.sprints.new(sprint_params)
      sprint.save!
      EventBus.publish('sprint.created', actor: current_user, subject: sprint, team:, sprint:)
      success(payload: { sprint: }, message: I18n.t('sprints.messages.created'))
    rescue ActiveRecord::RecordInvalid => e
      error(e.record.errors.full_messages.to_sentence)
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to create sprints', http_status: 403)
    end

    private

    def sprint_params
      (params[:sprint] || {}).slice(*ATTRIBUTES)
    end
  end
end
