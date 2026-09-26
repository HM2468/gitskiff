# frozen_string_literal: true

# Chart.js configs for the repo Insights page (rendered by the `chart`
# Stimulus controller). Input comes from Repos::InsightsService#call.
module RepoInsightsHelper
  ACCESS_TYPE_COLORS = {
    'web_view'     => '#0284c7',
    'ssh_pull'     => '#10b981',
    'http_pull'    => '#34d399',
    'download_zip' => '#9ca3af',
    'ssh_push'     => '#8b5cf6',
    'http_push'    => '#a78bfa',
    'web_push'     => '#f59e0b'
  }.freeze

  CONTRIBUTION_COLORS = {
    pushes:     '#10b981',
    prs_opened: '#0284c7',
    prs_merged: '#8b5cf6',
    issues:     '#f59e0b'
  }.freeze

  def access_trend_chart(trend)
    {
      type: 'line',
      data: {
        labels: trend[:labels],
        datasets: trend[:series].map do |type, data|
          color = ACCESS_TYPE_COLORS.fetch(type, '#9ca3af')
          { label: t("repos.insights.access_types.#{type}"), data:, borderColor: color, backgroundColor: color,
            tension: 0.35, borderWidth: 2, pointRadius: 0, pointHoverRadius: 4 }
        end
      },
      options: {
        plugins: { legend: { display: true } },
        scales: { x: { ticks: { maxTicksLimit: 10, maxRotation: 0 } } }
      }
    }
  end

  # Legend labels carry the percentage too, so slices too small for an
  # on-slice label are still readable.
  def language_chart(languages)
    {
      type: 'pie',
      data: {
        labels: languages.map { |lang| "#{lang[:language]} #{lang[:percent]}%" },
        datasets: [ {
          data: languages.pluck(:percent),
          backgroundColor: languages.map { |lang| lang[:color].presence || '#9ca3af' },
          borderWidth: 2, borderColor: '#fff', hoverOffset: 6
        } ]
      },
      options: { plugins: { sliceLabels: { display: true, suffix: '%' } } }
    }
  end

  def contribution_chart(rows)
    {
      type: 'bar',
      data: {
        labels: rows.pluck(:name),
        datasets: CONTRIBUTION_COLORS.map do |key, color|
          { label: t("repos.insights.contribution_kinds.#{key}"), data: rows.pluck(key),
            backgroundColor: color, borderRadius: 3, maxBarThickness: 16 }
        end
      },
      options: {
        indexAxis: 'y',
        plugins: { legend: { display: true } },
        scales: { x: { stacked: true, grid: { display: true } }, y: { stacked: true, grid: { display: false } } }
      }
    }
  end
end
