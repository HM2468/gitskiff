# frozen_string_literal: true

class Sprint < ActiveRecord::Base
  STATUSES = %w[planned active completed].freeze

  belongs_to :team
  has_many :tickets, dependent: :nullify

  validates :title, presence: true, uniqueness: { scope: :team_id }
  validates :status, inclusion: { in: STATUSES }
  validate :end_date_not_before_start_date

  scope :planned, -> { where(status: 'planned') }
  scope :active, -> { where(status: 'active') }
  scope :completed, -> { where(status: 'completed') }

  def total_count
    tickets.active.count
  end

  def completed_count
    tickets.active.closed.count
  end

  def progress
    total = total_count
    return 0 if total.zero?

    completed_count.fdiv(total)
  end

  private

  def end_date_not_before_start_date
    return if start_date.blank? || end_date.blank? || end_date >= start_date

    errors.add(:end_date, :invalid)
  end
end
