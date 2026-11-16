# frozen_string_literal: true

module Sprints
  # Bulk (re)assignment of tickets to a sprint. Blank sprint_id moves tickets
  # back to the backlog. Shared by the planning page's drag-and-drop and
  # checkbox bulk actions.
  class MoveTicketsService < Service::TeamBase
    MAX_BATCH = 200

    def call
      return error('You do not have permission to plan sprints', http_status: 403) unless can?(current_user, :update_sprint, team)

      ids = Array(params[:ticket_ids]).map(&:to_i).select(&:positive?).uniq.first(MAX_BATCH)
      return error(I18n.t('sprints.errors.no_tickets_selected'), http_status: 422) if ids.empty?

      target = resolve_target
      return error(I18n.t('sprints.errors.invalid_move_target'), http_status: 422) if target == :invalid

      moved = if target
                # attach_tickets! syncs the sprint-managed due dates
                target.attach_tickets!(team.tickets.active.where(id: ids))
              else
                # Backlog: the due date keeps its synced value, manual edits
                # become possible again
                team.tickets.active.where(id: ids).update_all(sprint_id: nil, updated_at: Time.current)
              end
      success(payload: { moved_count: moved, sprint: target },
              message: I18n.t('sprints.planning.moved', count: moved))
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to plan sprints', http_status: 403)
    end

    private

    def resolve_target
      return nil if params[:sprint_id].blank?

      team.sprints.where.not(status: 'completed').find_by(id: params[:sprint_id]) || :invalid
    end
  end
end
