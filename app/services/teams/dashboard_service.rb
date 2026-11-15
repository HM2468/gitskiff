# frozen_string_literal: true

module Teams
  # Team-wide statistics for the team dashboard: KPI numbers, chart series
  # (ticket trend / phases / priorities / workload, code activity) and the
  # mid-bar widgets (active sprint, my work). Everything is limited to the
  # repos and tickets the current member can read.
  class DashboardService
    TREND_WEEKS   = 12
    ACTIVITY_DAYS = 30
    WORKLOAD_TOP  = 8
    OPEN_PHASES   = %w[open progressing].freeze

    attr_reader :user, :team

    def initialize(user, team)
      @user = user
      @team = team
    end

    def call
      {
        kpis:,
        ticket_trend:,
        ticket_phases:,
        ticket_priorities:,
        workload:,
        code_activity:,
        pr_trend:,
        active_sprint:,
        my_work:
      }
    end

    private

    def policy_scope
      @policy_scope ||= TeamPolicy::Scope.new(user, team)
    end

    def repos
      @repos ||= Repos::ListService.new(user, team).base_scope
    end

    def repo_ids
      @repo_ids ||= repos.pluck(:id)
    end

    def tickets
      @tickets ||= policy_scope.resolve_tickets.unscope(:order)
    end

    def open_tickets
      tickets.joins(:ticket_state).where(ticket_states: { phase: OPEN_PHASES })
    end

    def pull_requests
      PullRequest.where(repo_id: repo_ids)
    end

    def push_logs
      AccessLog.where(repo_id: repo_ids, access_type: AccessLog::PUSH_TYPES)
    end

    def kpis
      since = ACTIVITY_DAYS.days.ago
      {
        repos:          repo_ids.size,
        active_repos:   push_logs.where(created_at: since..).distinct.count(:repo_id),
        tickets:        tickets.count,
        open_tickets:   open_tickets.count,
        overdue:        open_tickets.overdue_tickets.count,
        open_prs:       pull_requests.opened.count,
        merged_prs:     pull_requests.where(state_int: PullRequest::STATE_INT[:merged], closed_at: since..).count,
        sprints:        team.sprints.count,
        members:        team.all_team_members.where(active: true).count,
        active_members: AccessLog.where(repo_id: repo_ids, created_at: since..).distinct.count(:user_id),
        knowledge_base: team.knowledge_base.present?
      }
    end

    # Weekly created vs. closed tickets. Close time comes from the state
    # change operate logs (tickets have no closed_at column).
    def ticket_trend
      weeks   = trend_weeks
      created = tickets.where(created_at: weeks.first..)
                       .group(Arel.sql("date_trunc('week', tickets.created_at)")).count
      closed_state_ids = TicketState.where(phase: 'closed').select(:id)
      closed = OperateLog.where(target_type: 'Ticket', change_type: 'TicketState',
                                after_change_id: closed_state_ids, target_id: tickets.select(:id))
                         .where(created_at: weeks.first..)
                         .group(Arel.sql("date_trunc('week', operate_logs.created_at)"))
                         .distinct.count(:target_id)
      {
        labels:  weeks.map { |w| I18n.l(w.to_date, format: :short) },
        created: weeks.map { |w| week_value(created, w) },
        closed:  weeks.map { |w| week_value(closed, w) }
      }
    end

    def ticket_phases
      counts = tickets.joins(:ticket_state).group('ticket_states.phase').count
      TicketAttributes::STATE_PHASES.map { |phase| { phase:, count: counts[phase].to_i } }
    end

    # Open tickets per priority, highest priority (lowest level) first.
    def ticket_priorities
      counts = open_tickets.group(:priority_id).count
      priorities = TicketPriority.where(id: counts.keys).order(:level).to_a
      rows = priorities.map { |p| { name: p.display_name, color: p.color.presence, count: counts[p.id] } }
      none = counts.except(*priorities.map(&:id)).values.sum
      rows << { name: nil, color: nil, count: none } if none.positive?
      rows
    end

    # Open tickets per assignee, busiest first.
    def workload
      counts = open_tickets.where.not(assignee_id: [ 0, nil ]).group(:assignee_id).count
      top    = counts.sort_by { |_id, count| -count }.first(WORKLOAD_TOP)
      users  = User.where(id: top.map(&:first)).index_by(&:id)
      rows   = top.filter_map { |id, count| (u = users[id]) && { name: u.name.presence || u.username, count: } }
      unassigned = open_tickets.where(assignee_id: [ 0, nil ]).count
      { rows:, unassigned: }
    end

    # Daily pushes over the last ACTIVITY_DAYS days.
    def code_activity
      days   = ((ACTIVITY_DAYS - 1).days.ago.to_date..Date.current).to_a
      counts = push_logs.where(created_at: days.first.beginning_of_day..).group(:year, :month, :day).count
      {
        labels: days.map { |d| I18n.l(d, format: :short) },
        pushes: days.map { |d| counts[[ d.year, d.month, d.day ]].to_i }
      }
    end

    # Weekly opened vs. merged pull requests.
    def pr_trend
      weeks  = trend_weeks
      opened = pull_requests.where(created_at: weeks.first..)
                            .group(Arel.sql("date_trunc('week', pull_requests.created_at)")).count
      merged = pull_requests.where(state_int: PullRequest::STATE_INT[:merged], closed_at: weeks.first..)
                            .group(Arel.sql("date_trunc('week', pull_requests.closed_at)")).count
      {
        labels: weeks.map { |w| I18n.l(w.to_date, format: :short) },
        opened: weeks.map { |w| week_value(opened, w) },
        merged: weeks.map { |w| week_value(merged, w) }
      }
    end

    def active_sprint
      sprint = team.sprints.active.first || team.sprints.planned.order(:start_date).first
      return unless sprint

      # Only the sprint itself is consumed — the dashboard stat-card hint
      # shows its title. The per-ticket counts lived in the removed
      # "current sprint" mid-bar card.
      { sprint: }
    end

    def my_work
      mine = open_tickets.where(assignee_id: user.id)
      {
        assigned: mine.count,
        overdue:  mine.overdue_tickets.count,
        created:  open_tickets.where(author_id: user.id).count,
        my_prs:   pull_requests.opened.where(author_id: user.id).count
      }
    end

    def trend_weeks
      @trend_weeks ||= begin
        first = (TREND_WEEKS - 1).weeks.ago.beginning_of_week
        (0...TREND_WEEKS).map { |i| first + i.weeks }
      end
    end

    # date_trunc keys come back as Time; match on the week's date.
    def week_value(counts, week)
      counts.sum { |time, count| time.to_date == week.to_date ? count : 0 }
    end
  end
end
