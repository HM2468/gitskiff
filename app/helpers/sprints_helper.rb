# frozen_string_literal: true

module SprintsHelper
  SPRINT_STATUS_BADGE_CLASSES = {
    'planned' => 'bg-gray-100 text-gray-700',
    'active' => 'bg-blue-50 text-blue-700',
    'completed' => 'bg-green-50 text-green-700'
  }.freeze

  def sprint_status_badge(sprint)
    classes = SPRINT_STATUS_BADGE_CLASSES.fetch(sprint.status, SPRINT_STATUS_BADGE_CLASSES['planned'])
    content_tag :span, t("sprints.statuses.#{sprint.status}"),
                class: "inline-flex rounded-full px-2 py-0.5 text-xs font-medium #{classes}"
  end

  def sprint_date_range(sprint)
    [sprint.start_date, sprint.end_date].compact.map { |date| l(date) }.join(' – ')
  end
end
