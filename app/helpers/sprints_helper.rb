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
    [ sprint.start_date, sprint.end_date ].compact.map { |date| l(date) }.join(' – ')
  end

  # The deadline of a running sprint as one colored label: the days left,
  # "ends today" on the last day and "overdue" once the end date is past (a
  # sprint ending today is not overdue yet, like Ticket.overdue_tickets).
  # Nil without an end date or when the sprint is not running.
  def sprint_remaining_tag(sprint)
    remaining = sprint.remaining_days
    return if remaining.nil?

    text, classes =
      if remaining.positive?
        [ t('sprints.days_remaining', count: remaining), remaining <= 2 ? 'text-amber-600' : 'text-gray-600' ]
      elsif remaining.zero?
        [ t('sprints.ends_today'), 'text-amber-600' ]
      else
        [ t('sprints.overdue'), 'text-red-600' ]
      end
    content_tag :span, text, class: "font-medium #{classes}"
  end

  # The phases of the progress bar's segments, left to right, and the three
  # the legend counts next to it (rejected shows in the bar only). A phase
  # value is read from the enum (TicketState.phases[:resolved]) — the
  # TicketState.phase_* methods are scopes.
  SPRINT_BAR_PHASES    = TicketState.phases.values_at(:resolved, :progressing, :not_started, :rejected).freeze
  SPRINT_LEGEND_PHASES = TicketAttributes::STATE_PHASES.excluding(TicketState.phases[:rejected]).freeze

  # The progress of a sprint from its per-phase ticket counts ({ phase =>
  # count }): the counts keyed by phase, their total, the finished share
  # (resolved + rejected) in percent, the bar's [count, phase] segments and
  # the legend's [phase, count] pairs — one computation for the list cards,
  # the detail page and the board's summary.
  def sprint_phase_stats(phase_counts)
    counts   = TicketAttributes::STATE_PHASES.index_with { |phase| phase_counts[phase].to_i }
    total    = counts.values.sum
    finished = TicketAttributes::FINISHED_PHASES.sum { |phase| counts[phase] }
    {
      counts:,
      total:,
      percent: total.zero? ? 0 : (finished * 100.0 / total).round,
      segments: SPRINT_BAR_PHASES.map { |phase| [ counts[phase], phase ] },
      legend: SPRINT_LEGEND_PHASES.map { |phase| [ phase, counts[phase] ] }
    }
  end
end
