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

  def ticket_trend_chart(trend)
    {
      type: 'line',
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

  def ticket_phase_chart(phases)
    {
      type: 'doughnut',
      data: {
        labels: phases.map { |row| t("teams.settings.ticket_state.phases.#{row[:phase]}") },
        datasets: [ {
          data: phases.pluck(:count),
          backgroundColor: phases.map { |row| PHASE_COLORS[row[:phase]] },
          borderWidth: 2, borderColor: '#fff', hoverOffset: 6
        } ]
      },
      options: { cutout: '68%' }
    }
  end

  def ticket_priority_chart(priorities)
    {
      type: 'doughnut',
      data: {
        labels: priorities.map { |row| row[:name] || t('teams.dashboard.charts.no_priority') },
        datasets: [ {
          data: priorities.pluck(:count),
          backgroundColor: priorities.map { |row| row[:color] || CHART_COLORS[:gray] },
          borderWidth: 2, borderColor: '#fff', hoverOffset: 6
        } ]
      },
      options: { cutout: '68%' }
    }
  end

  def workload_chart(workload)
    {
      type: 'bar',
      data: {
        labels: workload[:rows].pluck(:name),
        datasets: [ {
          label: t('teams.dashboard.charts.open_tickets'),
          data: workload[:rows].pluck(:count),
          backgroundColor: CHART_COLORS[:violet], borderRadius: 4, barThickness: 14
        } ]
      },
      options: {
        indexAxis: 'y',
        scales: { x: { grid: { display: true } }, y: { grid: { display: false } } }
      }
    }
  end

  def code_activity_chart(activity)
    {
      type: 'bar',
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
