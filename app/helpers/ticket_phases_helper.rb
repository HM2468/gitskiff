# frozen_string_literal: true

# Ticket phases are categories (TicketAttributes::STATE_PHASES), never shown
# like a state: a phase is its fixed icon + label in the phase color, a
# ticket's state is the dot + title pill. Labels come from ticket_phases.*.
module TicketPhasesHelper
  def ticket_phase_label(phase)
    t("ticket_phases.#{phase}")
  end

  # Icon + label, e.g. board column headers and group titles.
  def ticket_phase_tag(phase, extra_class: nil)
    tag.span(class: [ 'phase-tag', "phase-#{phase}", extra_class ]) do
      safe_join([ ticket_phase_icon(phase), tag.span(ticket_phase_label(phase)) ])
    end
  end

  def ticket_phase_icon(phase, extra_class: nil)
    remix_icon(:"phase_#{phase}", extra_class: [ 'phase-icon', "phase-#{phase}", extra_class ].compact.join(' '))
  end
end
