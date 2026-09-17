# frozen_string_literal: true

module Sprints
  # Data for the backlog planning page: paginated backlog tickets (left pane)
  # plus active/planned sprints with their tickets (right pane).
  class PlanningService < Service::TeamBase
    include Pageable

    def call
      return error('You do not have permission to view sprints', http_status: 403) unless can?(current_user, :read_sprint, team)

      sprints = sprint_groups
      success(payload: {
        backlog_tickets:,
        sprints:,
        selected_sprint: sprints.find { |s| s.id == params[:sprint_id].to_i } || sprints.find(&:active?) || sprints.first,
        filter_options: Tickets::DashboardFilterOptionsService.new(team, current_user).call,
        can_move: can?(current_user, :update_sprint, team),
        can_create: can?(current_user, :create_sprint, team)
      })
    rescue Pundit::OutOfTeam, Pundit::UnActiveMemberError
      error('You do not have permission to view sprints', http_status: 403)
    end

    private

    # Backlog = visible tickets with no sprint that are still open/progressing;
    # closed/rejected tickets have nothing left to plan.
    def backlog_tickets
      scope = TeamPolicy::Scope.new(current_user, team).resolve_tickets
                               .where(sprint_id: nil)
                               .joins(:ticket_state).where(ticket_states: { phase: %w[open progressing] })
                               .includes(:ticket_state, :ticket_type, :assignee, :repo)
      scope = filter_title(scope)
      scope = filter_ticket_type(scope)
      scope = filter_assignee(scope)
      scope.order(updated_at: :desc).page(page).per(per_page)
    end

    def sprint_groups
      team.sprints.where.not(status: 'completed')
          .order(Arel.sql("status = 'active' DESC"), Arel.sql('start_date ASC NULLS LAST'), created_at: :asc)
          .includes(tickets: :ticket_state)
    end

    def filter_title(tickets)
      query = params[:q].to_s.strip
      return tickets if query.blank?

      escaped = ActiveRecord::Base.sanitize_sql_like(query.downcase)
      tickets.joins_title.where('LOWER(fv_title.value_text) LIKE ?', "%#{escaped}%")
    end

    def filter_ticket_type(tickets)
      id = params[:ticket_type_id].to_i
      id.positive? ? tickets.where(field_set_id: id) : tickets
    end

    def filter_assignee(tickets)
      value = params[:assignee_id].to_s
      return tickets if value.blank?
      return tickets.where(assignee_id: [nil, 0]) if value == 'unassigned'

      id = value.to_i
      id.positive? ? tickets.where(assignee_id: id) : tickets
    end
  end
end
