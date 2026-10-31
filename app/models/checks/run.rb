# frozen_string_literal: true

module Checks
  class Run < ActiveRecord::Base
    include JsonbFields
    include CicdRecordValidations
    include CheckLifecycle

    KINDS = %w[pipeline check status analysis review].freeze

    belongs_to :repo
    belongs_to :integration, class_name: 'Cicd::Integration', optional: true, inverse_of: :check_runs
    belongs_to :integration_repo, class_name: 'Cicd::IntegrationRepo', optional: true, inverse_of: :check_runs
    belongs_to :pull_request, optional: true
    belongs_to :triggered_by, class_name: 'User', optional: true
    belongs_to :parent_run, class_name: 'Checks::Run', optional: true, inverse_of: :child_runs
    has_many :child_runs, class_name: 'Checks::Run', foreign_key: :parent_run_id,
             inverse_of: :parent_run, dependent: :restrict_with_error

    jsonb_fields :detail, Schema::RUN_DETAIL
    attr_readonly :repo_id, :integration_id, :integration_repo_id, :source_key, :check_key, :kind,
                  :head_sha, :base_sha, :external_id, :attempt, :idempotency_key, :execution_created_at

    source_identity
    team_cicd_repository
    same_owner :pull_request, :repo_id
    same_owner :parent_run, :repo_id
    acyclic_parent :parent_run
    validates :check_key, :name, presence: true, length: { maximum: 255 }
    validates :head_sha, format: { with: SHA_PATTERN }
    validates :base_sha, format: { with: SHA_PATTERN }, allow_nil: true
    validates :kind, inclusion: { in: KINDS }
    validates :execution_created_at, presence: true
    validates :completed_at, presence: true, if: -> { status == 'completed' }
    validates :ref, length: { maximum: 255 }, allow_nil: true
    validates :idempotency_key, uniqueness: { scope: [ :repo_id, :source_key ] }, allow_nil: true
    validate :validate_binding

    scope :for_commit, ->(repo, sha) { where(repo_id: repo.respond_to?(:id) ? repo.id : repo, head_sha: sha) }
    scope :latest_first, -> { order(execution_created_at: :desc, attempt: :desc, id: :desc) }

    private

    def validate_binding
      if integration_repo && (integration_repo.integration_id != integration_id || integration_repo.repo_id != repo_id)
        errors.add(:integration_repo, :invalid)
      end
      errors.add(:integration, :invalid) if integration && repo && !integration.scoped_to_repo?(repo)
      if new_record? && integration && (!integration.enabled? || !integration_repo&.enabled?)
        errors.add(:integration_repo, :invalid)
      end
    end
  end
end
