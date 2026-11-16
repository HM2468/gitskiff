# frozen_string_literal: true

module Sprints
  class CompleteService < Service::TeamBase
    # params[:rollover_sprint_id] — target sprint for unfinished tickets; blank means back to backlog
    def call
      sprint = team.sprints.find(params[:id])
      return error('You do not have permission to update this sprint', http_status: 403) unless can?(current_user, :update_sprint, team)
      return error(I18n.t('sprints.errors.invalid_transition'), http_status: 422) unless sprint.may_complete?

      target = rollover_target(sprint)
      return error(I18n.t('sprints.errors.invalid_rollover_target'), http_status: 422) if target == :invalid

      completed = false
      ActiveRecord::Base.transaction do
        if target
          # Rollover re-adopts the tickets: due dates re-sync to the target
          # sprint's end date via attach_tickets!
          target.attach_tickets!(sprint.unfinished_tickets)
        else
          # Backlog: due dates keep their synced values
          sprint.unfinished_tickets.update_all(sprint_id: nil, updated_at: Time.current)
        end
        completed = sprint.complete!
        raise ActiveRecord::Rollback unless completed
      end
      return error(sprint.errors.full_messages.to_sentence) unless completed

      EventBus.publish('sprint.finished', actor: current_user, subject: sprint, team:, sprint:)

      success(payload: { sprint: }, message: I18n.t('sprints.messages.completed'))
    rescue ActiveRecord::RecordNotFound
      error('Sprint not found', http_status: 404)
    rescue ActiveRecord::RecordInvalid => e
      error(e.record.errors.full_messages.to_sentence)
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to update this sprint', http_status: 403)
    end

    private

    def rollover_target(sprint)
      return nil if params[:rollover_sprint_id].blank?

      target = team.sprints.planned.find_by(id: params[:rollover_sprint_id])
      return :invalid if target.nil? || target.id == sprint.id

      target
    end
  end
end
