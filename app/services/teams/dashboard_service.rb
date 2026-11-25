# frozen_string_literal: true

module Teams
  # Team home data: the trend charts and the open pull requests, limited to
  # the repos and tickets the current member can read.
  class DashboardService
    TREND_WEEKS   = 12
    ACTIVITY_DAYS = 30
    CHART_DATE_FORMAT = '%m-%d'
    WORKLOAD_TOP  = 8

    attr_reader :user, :team

    # zone: the viewer's time zone (viewer_time_zone) for "today" and the
    # per-day / per-week buckets; instants stay UTC.
    def initialize(user, team, zone: Time.zone)
      @user = user
      @team = team
      @zone = LocalDay.zone(zone)
    end

    def call
      {
        ticket_trend:,
        ticket_phases:,
        ticket_priorities:,
        workload:,
        code_activity:,
        pr_trend:
      }
    end

    # Modern events share a push ID across ref updates. Legacy events
    # without a push ID count individually.
    def code_activity
      today = local_today
      days = ((today - (ACTIVITY_DAYS - 1))..today).to_a
      push_key = Arel.sql("COALESCE(substring(events.source_key FROM '^push:[0-9]+:'), 'event:' || events.id)")
      counts = Event.code_push.where(repo_id: repo_ids)
                    .where(created_at: days.first.in_time_zone(zone)...(today + 1).in_time_zone(zone))
                    .group(Arel.sql("(#{local_timestamp_sql('events.created_at')})::date"))
                    .distinct.count(push_key)
      { labels: days.map { |day| day.strftime(CHART_DATE_FORMAT) },
        periods: days.map(&:iso8601), pushes: days.map { |day| counts[day].to_i } }
    end

    def open_pull_requests = pull_requests.opened

    # Unfinished tickets of the active sprints — the team home mid-bar count
    def unfinished_sprint_tickets
      tickets.not_finished.where(sprint_id: team.sprints.active.select(:id))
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
      tickets.not_finished
    end

    def pull_requests
      policy_scope.resolve_pull_requests.where(repo_id: repo_ids)
    end

    # Weekly created vs. resolved tickets. Resolve time comes from the state
    # change operate logs (tickets have no resolved_at column).
    def ticket_trend
      weeks   = trend_weeks
      created = tickets.where(created_at: weeks.first..)
                       .group(local_week_sql('tickets.created_at')).count
      resolved_state_ids = TicketState.phase_resolved.select(:id)
      resolved = OperateLog.where(target_type: 'Ticket', change_type: 'TicketState',
                                  after_change_id: resolved_state_ids, target_id: tickets.select(:id))
                         .where(created_at: weeks.first..)
                         .group(local_week_sql('operate_logs.created_at'))
                         .distinct.count(:target_id)
      {
        labels:  weeks.map { |w| w.strftime(CHART_DATE_FORMAT) },
        periods: week_periods(weeks),
        created: weeks.map { |w| week_value(created, w) },
        resolved: weeks.map { |w| week_value(resolved, w) }
      }
    end

    def ticket_phases
      counts = tickets.joins(:ticket_state).group('ticket_states.phase').count
      TicketAttributes::STATE_PHASES.map { |phase| { phase:, count: counts[phase].to_i } }
    end

    def ticket_priorities
      counts = open_tickets.left_joins(:ticket_type).group('ticket_types.ticket_priority_set_id', 'tickets.priority_id').count
      priorities = TicketPriority.where(ticket_priority_set_id: counts.keys.map(&:first).compact.uniq).order(:level, :id)
      rows = priorities.filter_map do |priority|
        key = [ priority.ticket_priority_set_id, priority.level ]
        next unless (count = counts.delete(key))

        { name: priority.display_name, color: priority.color.presence, count:, filter: key.join(':') }
      end
      none = counts.values.sum
      rows << { name: nil, color: nil, count: none, filter: 'none' } if none.positive?
      rows
    end

    # Open tickets per assignee, busiest first.
    def workload
      counts = open_tickets.where.not(assignee_id: [ 0, nil ]).group(:assignee_id).count
      top    = counts.sort_by { |_id, count| -count }.first(WORKLOAD_TOP)
      users  = User.where(id: top.map(&:first)).index_by(&:id)
      rows   = top.filter_map { |id, count| (u = users[id]) && { id:, name: u.name.presence || u.username, count: } }
      unassigned = open_tickets.where(assignee_id: [ 0, nil ]).count
      { rows:, unassigned: }
    end

    # Weekly opened vs. merged pull requests.
    def pr_trend
      weeks  = trend_weeks
      opened = pull_requests.where(created_at: weeks.first..)
                            .group(local_week_sql('pull_requests.created_at')).count
      merged = pull_requests.where(state_int: PullRequest::STATE_INT[:merged], closed_at: weeks.first..)
                            .group(local_week_sql('pull_requests.closed_at')).count
      {
        labels: weeks.map { |w| w.strftime(CHART_DATE_FORMAT) },
        periods: week_periods(weeks),
        opened: weeks.map { |w| week_value(opened, w) },
        merged: weeks.map { |w| week_value(merged, w) }
      }
    end

    def week_periods(weeks)
      weeks.map do |week|
        start = week.to_date
        "#{start.iso8601} – #{(start + 6).iso8601}"
      end
    end

    def trend_weeks
      @trend_weeks ||= begin
        first = (Time.current.in_time_zone(zone) - (TREND_WEEKS - 1).weeks).beginning_of_week
        (0...TREND_WEEKS).map { |i| first + i.weeks }
      end
    end

    attr_reader :zone

    def local_today = LocalDay.today(zone)

    # A UTC timestamp column as the viewer's local wall-clock time
    def local_timestamp_sql(column)
      "(#{column} AT TIME ZONE 'UTC' AT TIME ZONE #{ActiveRecord::Base.connection.quote(zone.tzinfo.name)})"
    end

    # The viewer-local week a UTC timestamp column falls in
    def local_week_sql(column) = Arel.sql("date_trunc('week', #{local_timestamp_sql(column)})")

    # date_trunc keys come back as Time; match on the week's date.
    def week_value(counts, week)
      counts.sum { |time, count| time.to_date == week.to_date ? count : 0 }
    end
  end
end
