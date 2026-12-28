# frozen_string_literal: true

# == Schema Information
#
# Table name: sprints
#
#  id           :integer          not null, primary key
#  completed_at :datetime
#  description  :text
#  end_date     :date
#  start_date   :date
#  started_at   :datetime
#  status       :string           default("planned"), not null
#  title        :string           not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  team_id      :integer          not null
#
# Indexes
#
#  index_sprints_on_team_id                 (team_id)
#  index_sprints_on_team_id_and_start_date  (team_id,start_date)
#  index_sprints_on_team_id_and_status      (team_id,status)
#  index_sprints_on_team_id_and_title       (team_id,title) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (team_id => teams.id)
#
class Sprint < ActiveRecord::Base
  include AASM

  STATUSES = %w[planned active completed].freeze

  belongs_to :team
  has_many :tickets, dependent: :nullify

  validates :title, presence: true, uniqueness: { scope: :team_id }
  validates :status, inclusion: { in: STATUSES }
  validate :end_date_not_before_start_date

  # Several sprints of one team may be active at the same time. Code that
  # needs a single active sprint must pick one deterministically.
  scope :planned, -> { where(status: 'planned') }
  scope :active, -> { where(status: 'active') }
  scope :completed, -> { where(status: 'completed') }

  aasm column: :status do
    state :planned, initial: true
    state :active
    state :completed

    # NOTE: transition-level `after` runs before persistence; event-level `after` runs after it
    event :start do
      transitions from: :planned, to: :active, after: -> { self.started_at = Time.current }
    end

    event :complete do
      transitions from: :active, to: :completed, after: -> { self.completed_at = Time.current }
    end

    event :reopen do
      transitions from: :completed, to: :active, after: -> { self.completed_at = nil }
    end
  end

  # Defaults for the new-sprint form: title "Sprint N", starts right after the
  # latest sprint, two-week length
  def self.build_default(team)
    last_end = team.sprints.maximum(:end_date)
    start_date = [ last_end&.next_day, Date.current ].compact.max
    existing = team.sprints.where("title LIKE 'Sprint %'").pluck(:title).to_set
    n = team.sprints.count + 1
    n += 1 while existing.include?("Sprint #{n}")
    team.sprints.new(title: "Sprint #{n}", start_date:, end_date: start_date + 13.days)
  end

  def unfinished_tickets
    tickets.active.joins(:ticket_state).where.not(ticket_states: { phase: TicketAttributes::FINISHED_PHASES })
  end

  # Bulk-assigns tickets to this sprint and syncs their sprint-managed due
  # dates. Used by the planning move and the complete-rollover paths, whose
  # update_all bypasses the Ticket after_save sync. Detaching to the backlog
  # stays with the callers: the due date keeps its synced value there.
  # +relation+ is a ticket scope already constrained by the caller.
  def attach_tickets!(relation)
    moved = relation.update_all(sprint_id: id, updated_at: Time.current)
    sync_ticket_deadlines! if end_date.present?
    moved
  end

  # Re-syncs the due date of every active ticket in this sprint to end_date
  # (end of day), clearing start dates that would fall after it. No-op when
  # end_date is blank.
  def sync_ticket_deadlines!
    return if end_date.blank?

    tickets.active.includes(:ticket_field_values, ticket_type: :ticket_fields)
           .find_each(&:sync_sprint_deadline!)
  end

  def total_count
    tickets.active.count
  end

  def completed_count
    tickets.active.phase_resolved.count
  end

  def progress
    total = total_count
    return 0 if total.zero?

    finished = tickets.active.joins(:ticket_state).where(ticket_states: { phase: TicketAttributes::FINISHED_PHASES }).count
    finished.fdiv(total)
  end

  def remaining_days
    return nil if end_date.blank? || !active?

    (end_date - Date.current).to_i
  end

  private

  def end_date_not_before_start_date
    return if start_date.blank? || end_date.blank? || end_date >= start_date

    errors.add(:end_date, :invalid)
  end
end
