# frozen_string_literal: true

# == Schema Information
#
# Table name: cicd_integration_events
#
#  id             :bigint(8)        not null, primary key
#  attempts       :integer          default(0), not null
#  direction      :string(8)        not null
#  next_retry_at  :datetime
#  processed_at   :datetime
#  request        :jsonb            not null
#  result         :jsonb            not null
#  state          :string(16)       not null
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  delivery_id    :string(255)
#  integration_id :bigint(8)        not null
#  repo_id        :bigint(8)
#
# Indexes
#
#  index_cicd_integration_events_on_integration_id_and_created_at  (integration_id,created_at)
#  index_cicd_integration_events_on_repo_id                        (repo_id)
#  uq_cicd_event_delivery                                          (integration_id,direction,delivery_id) UNIQUE WHERE (delivery_id IS NOT NULL)
#
# Foreign Keys
#
#  fk_rails_...  (integration_id => cicd_integrations.id)
#  fk_rails_...  (repo_id => repos.id)
#
module Cicd
  class IntegrationEvent < ActiveRecord::Base
    include JsonbFields

    STATES = %w[processing processed ignored failed].freeze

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
