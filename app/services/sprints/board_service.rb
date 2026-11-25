# frozen_string_literal: true

module Sprints
  # Tickets in one active sprint, grouped by phase and narrowed by a filter.
  # zone (in params): the viewer's time zone, for "overdue" day boundaries.
  class BoardService < Service::TeamBase
    include PageSizes

    PHASES  = TicketAttributes::STATE_PHASES
    FILTERS = %w[all overdue unassigned].freeze
    # Tickets shown per phase column; more link into the sprint page
    COLUMN_LIMIT = PAGE_SIZE_MAX

    def call
      return error('You do not have permission to view sprints', http_status: 403) unless can?(current_user, :read_sprint, team)

      # Several sprints may run at once: the one ending first is the default
      sprints = team.sprints.active.order(end_date: :asc, start_date: :asc, id: :asc)
      sprint  = sprints.find { |s| s.id == params[:sprint_id].to_i } || sprints.first
      success(payload: {
        sprints:,
        sprint:,
        planned_sprints: team.sprints.planned.order(Arel.sql('start_date ASC NULLS LAST'), created_at: :asc),
        can_update: can?(current_user, :update_sprint, team),
        **board(sprint)
      })
    end

    private

    # nil when the team has no active sprint: the page shows its empty state
    def board(sprint)
      return {} unless sprint

      tickets      = visible_tickets.where(sprint_id: sprint.id)
      today        = LocalDay.today(params[:zone] || Time.zone)
      filter       = FILTERS.include?(params[:filter]) ? params[:filter] : 'all'
      overdue_ids  = tickets.overdue_tickets(today).ids.to_set
      filtered     = filter_scope(tickets, filter, today)
      columns = PHASES.to_h do |phase|
        rows = filtered.joins(:ticket_state).where(ticket_states: { phase: })
                       .includes(:ticket_state, :assignee, :repo, ticket_type: :ticket_priorities)
                       .order(Arel.sql('tickets.priority_id DESC NULLS LAST'), id: :asc)
                       .limit(COLUMN_LIMIT + 1).to_a
        [phase, { tickets: sort_overdue_first(rows.first(COLUMN_LIMIT), overdue_ids), overflow: rows.size > COLUMN_LIMIT }]
      end
      movable_ids = columns.values.flat_map { |column| column[:tickets] }
                           .select { |ticket| can?(current_user, :update_main, ticket) }.map(&:id).to_set
      {
        filter:,
        # { phase => ticket count }, the breakdown the sprint cards render
        phase_counts: tickets.joins(:ticket_state).group('ticket_states.phase').count,
        filter_counts: FILTERS.index_with { |value| filter_scope(tickets, value, today).count },
        overdue_ids:,
        columns:,
        movable_ids:,
        open_children_counts: open_children_counts(movable_ids)
      }
    end

    def open_children_counts(ids)
      return {} if ids.empty?

      query = Ticket.sanitize_sql_array([<<~SQL, ids.to_a, TicketAttributes::UNFINISHED_PHASES])
        WITH RECURSIVE descendants(root_id, id) AS (
          SELECT parent_id, id FROM tickets WHERE parent_id IN (?)
          UNION ALL
          SELECT descendants.root_id, tickets.id FROM tickets JOIN descendants ON tickets.parent_id = descendants.id
        )
        SELECT descendants.root_id, COUNT(*) FROM descendants
        JOIN tickets ON tickets.id = descendants.id
        JOIN ticket_states ON ticket_states.id = tickets.state_id
        WHERE ticket_states.phase IN (?)
        GROUP BY descendants.root_id
      SQL
      Ticket.connection.select_rows(query).to_h
    end

    def visible_tickets = TeamPolicy::Scope.new(current_user, team).resolve_tickets

    def filter_scope(tickets, filter, today)
      case filter
      when 'overdue'    then tickets.overdue_tickets(today)
      when 'unassigned' then tickets.where(assignee_id: [ nil, 0 ])
      else tickets
      end
    end

    # Highest priority first; within a priority, overdue tickets rise to the top
    def sort_overdue_first(tickets, overdue_ids)
      tickets.sort_by { |ticket| [ -(ticket.priority_id || -1), overdue_ids.include?(ticket.id) ? 0 : 1, ticket.id ] }
    end
  end
end
