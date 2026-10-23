# frozen_string_literal: true

module CheckLifecycle
  extend ActiveSupport::Concern

  STATUSES = %w[queued waiting in_progress completed].freeze
  CONCLUSIONS = %w[success failure neutral warning cancelled skipped timed_out action_required error].freeze

  included do
    validates :status, inclusion: { in: STATUSES }
    validates :conclusion, inclusion: { in: CONCLUSIONS }, allow_nil: true
    validates :attempt, numericality: { only_integer: true, greater_than_or_equal_to: 1 }
    validate :validate_conclusion_lifecycle
  end

  private

  def validate_conclusion_lifecycle
    if status == 'completed'
      errors.add(:conclusion, :blank) if conclusion.nil?
    elsif conclusion.present?
      errors.add(:conclusion, :invalid)
    end
    return unless persisted?

    if status_in_database == 'completed' && (status != status_in_database || conclusion != conclusion_in_database)
      errors.add(:status, :invalid)
    end
    if provider_updated_at && provider_updated_at_in_database && provider_updated_at < provider_updated_at_in_database
      errors.add(:provider_updated_at, :invalid)
    end
  end
end
