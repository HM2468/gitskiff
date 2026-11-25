# frozen_string_literal: true

# Chart.js configs for the team dashboard (rendered by the `chart` Stimulus
# controller). Input comes from Teams::DashboardService#call.
module TeamHomeHelper
  CHART_COLORS = {
    sky:     '#0969da',
    emerald: '#10b981',
    amber:   '#f59e0b',
    violet:  '#8b5cf6',
    gray:    '#9ca3af'
  }.freeze

  PHASE_COLORS = {
    'open'        => '#38bdf8',
    'progressing' => CHART_COLORS[:amber],
    'closed'      => CHART_COLORS[:emerald],
    'rejected'    => '#d1d5db'
  }.freeze

  # The current page URL with the given query parameters changed and the page
  # number dropped — the links of a filter chip row (shared/filter_chips).
  # A nil value removes the parameter.
  def filter_url(**changes)
    url_for(request.query_parameters.merge(changes.stringify_keys).except('page'))
  end

  def ticket_trend_chart(trend)
    {
      type: 'line',
      tooltipTitles: trend[:periods],
      data: {
        labels: trend[:labels],
        datasets: [
          line_dataset(t('teams.dashboard.charts.created'), trend[:created], CHART_COLORS[:sky]),
          line_dataset(t('teams.dashboard.charts.closed'), trend[:closed], CHART_COLORS[:emerald])
        ]
      },
      options: date_axis_options
    }
  end

  def ticket_phase_rows(team_path, phases)
    phases.map do |row|
      phase = row[:phase]
      { label: t("teams.settings.ticket_state.phases.#{phase}"), count: row[:count],
        color: PHASE_COLORS.fetch(phase), path: team_home_tickets_path(team_path, work: phase) }
    end
  end

  def ticket_priority_rows(team_path, priorities)
    priorities.map do |row|
      { label: row[:name] || t('teams.dashboard.charts.no_priority'), count: row[:count],
        color: row[:color] || CHART_COLORS[:gray],
        path: team_home_tickets_path(team_path, work: 'unfinished', priority: row[:filter]) }
    end
  end

  def workload_rows(team_path, workload)
    rows = workload[:rows].map do |row|
      { label: row[:name], count: row[:count], color: CHART_COLORS[:violet],
        path: team_home_tickets_path(team_path, work: 'unfinished', assignee_id: row[:id]) }
    end
    rows << { label: t('tickets.form.unassigned'), count: workload[:unassigned], color: CHART_COLORS[:gray],
              path: team_home_tickets_path(team_path, work: 'unfinished', assignee_id: 'unassigned') }
  end

  def code_activity_chart(activity)
    {
      type: 'bar',
      tooltipTitles: activity[:periods],
      data: {
        labels: activity[:labels],
        datasets: [ {
          label: t('teams.dashboard.charts.pushes'),
          data: activity[:pushes],
          backgroundColor: CHART_COLORS[:emerald], borderRadius: 3, maxBarThickness: 12
        } ]
      },
      options: date_axis_options
    }
  end

  def pr_trend_chart(trend)
    {
      type: 'bar',
      tooltipTitles: trend[:periods],
      data: {
        labels: trend[:labels],
        datasets: [
          { label: t('teams.dashboard.charts.pr_opened'), data: trend[:opened],
            backgroundColor: CHART_COLORS[:sky], borderRadius: 3, maxBarThickness: 12 },
          { label: t('teams.dashboard.charts.pr_merged'), data: trend[:merged],
            backgroundColor: CHART_COLORS[:violet], borderRadius: 3, maxBarThickness: 12 }
        ]
      },
      options: date_axis_options
    }
  end

  private

  def date_axis_options
    { scales: { x: { ticks: { minRotation: 45, maxRotation: 45, autoSkip: true } } } }
  end

  def line_dataset(label, data, color)
    {
      label:, data:, borderColor: color, backgroundColor: "#{color}1a",
      fill: true, tension: 0.35, borderWidth: 2, pointRadius: 0, pointHoverRadius: 4
    }
  end
end
