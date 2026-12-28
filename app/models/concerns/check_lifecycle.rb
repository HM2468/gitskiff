# frozen_string_literal: true

module CheckLifecycle
  extend ActiveSupport::Concern

  # A run's life, forward only: created QUEUED, RUNNING from the first
  # callback, COMPLETED with its conclusion (docs/design/cicd_design.md 6.2)
  QUEUED      = 'queued'
  IN_PROGRESS = 'in_progress'
  COMPLETED   = 'completed'
  STATUSES    = [ QUEUED, IN_PROGRESS, COMPLETED ].freeze
  CONCLUSIONS = %w[success failure neutral warning cancelled skipped timed_out action_required error].freeze

  included do
    validates :status, inclusion: { in: STATUSES }
    validates :conclusion, inclusion: { in: CONCLUSIONS }, allow_nil: true
    validates :attempt, numericality: { only_integer: true, greater_than_or_equal_to: 1 }
    validate :validate_conclusion_lifecycle
  end

  private

  def validate_conclusion_lifecycle
    if status == COMPLETED
      errors.add(:conclusion, :blank) if conclusion.nil?
    elsif conclusion.present?
      errors.add(:conclusion, :invalid)
    end
    return unless persisted?

    if status_in_database == COMPLETED && (status != status_in_database || conclusion != conclusion_in_database)
      errors.add(:status, :invalid)
    end
  end
end
