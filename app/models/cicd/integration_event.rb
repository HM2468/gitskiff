# frozen_string_literal: true

module Cicd
  class IntegrationEvent < ActiveRecord::Base
    include JsonbFields

    STATES = %w[received processing processed ignored failed].freeze

    belongs_to :integration, class_name: 'Cicd::Integration', inverse_of: :integration_events
    belongs_to :repo, optional: true

    jsonb_fields :request, Schema::PAYLOAD, accessors: false, redact: true
    jsonb_fields :result, Schema::PAYLOAD, accessors: false, redact: true
    attr_readonly :integration_id, :direction, :delivery_id, :request

    validates :direction, inclusion: { in: %w[in out] }
    validates :state, inclusion: { in: STATES }
    validates :attempts, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
    validates :delivery_id, length: { maximum: 255 },
              uniqueness: { scope: [ :integration_id, :direction ] }, allow_nil: true
    validates :delivery_id, format: { with: /\S/ }, allow_nil: true
    validate do
      errors.add(:repo, :invalid) if integration && repo && !integration.scoped_to_repo?(repo)
      errors.add(:repo_id, :invalid) if persisted? && repo_id_in_database && repo_id != repo_id_in_database
    end

    scope :retryable, -> { where(state: 'failed').where('next_retry_at IS NULL OR next_retry_at <= ?', Time.current) }

    # The integration page's delivery log reloads its frame (no markup is
    # broadcast; see Cicd::RunTransitions.broadcast)
    after_commit do
      Turbo::StreamsChannel.broadcast_action_later_to(
        [ integration, :deliveries ], action: :cicd_refresh, targets: Cicd::RunTransitions::REFRESH_TARGETS
      )
    end

    def event_name = request['event'].presence || (direction == 'in' ? 'callback' : nil)

    def run_id = request['run_id']
  end
end
