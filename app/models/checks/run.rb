# frozen_string_literal: true

module Checks
  class Run < ActiveRecord::Base
    include JsonbFields
    include CicdRecordValidations
    include CheckLifecycle

    KINDS = %w[pipeline check status analysis review].freeze
    REPORT_STATES = %w[pending ready failed].freeze

    belongs_to :repo
    belongs_to :integration, class_name: 'Cicd::Integration', optional: true, inverse_of: :check_runs
    belongs_to :integration_repo, class_name: 'Cicd::IntegrationRepo', optional: true, inverse_of: :check_runs
    belongs_to :pull_request, optional: true
    belongs_to :triggered_by, class_name: 'User', optional: true
    belongs_to :parent_run, class_name: 'Checks::Run', optional: true, inverse_of: :child_runs
    has_many :child_runs, class_name: 'Checks::Run', foreign_key: :parent_run_id,
             inverse_of: :parent_run, dependent: :restrict_with_error
    # Delete derived rows before steps/reports so their same-run foreign keys stay valid.
    has_many :findings, class_name: 'Checks::Finding', foreign_key: :run_id, inverse_of: :run, dependent: :delete_all
    has_many :test_results, class_name: 'Checks::TestResult', foreign_key: :run_id, inverse_of: :run, dependent: :delete_all
    has_many :metrics, class_name: 'Checks::Metric', foreign_key: :run_id, inverse_of: :run, dependent: :delete_all
    has_many :artifacts, class_name: 'Checks::Artifact', foreign_key: :run_id, inverse_of: :run, dependent: :delete_all
    has_many :reports, class_name: 'Checks::Report', foreign_key: :run_id, inverse_of: :run, dependent: :delete_all
    has_many :steps, class_name: 'Checks::Step', foreign_key: :run_id, inverse_of: :run, dependent: :delete_all
    has_many :deployments, foreign_key: :run_id, dependent: :nullify

    jsonb_fields :detail, Schema::RUN_DETAIL
    jsonb_fields :provider_data, Cicd::Schema::PAYLOAD, accessors: false, redact: true
    attr_readonly :repo_id, :integration_id, :integration_repo_id, :source_key, :check_key, :kind,
                  :head_sha, :base_sha, :external_id, :attempt, :idempotency_key, :correlation_key, :execution_created_at

    source_identity
    team_cicd_repository
    same_owner :pull_request, :repo_id
    same_owner :parent_run, :repo_id
    acyclic_parent :parent_run
    validates :check_key, :name, presence: true, length: { maximum: 255 }
    validates :head_sha, format: { with: SHA_PATTERN }
    validates :base_sha, format: { with: SHA_PATTERN }, allow_nil: true
    validates :kind, inclusion: { in: KINDS }
    validates :reports_state, inclusion: { in: REPORT_STATES }
    validates :execution_created_at, presence: true
    validates :completed_at, presence: true, if: -> { status == 'completed' }
    validates :ref, length: { maximum: 255 }, allow_nil: true
    validates :correlation_key, length: { maximum: 128 }, format: { with: /\S/ }, allow_nil: true
    validates :external_id, uniqueness: { scope: [ :repo_id, :source_key, :kind, :attempt ] }, allow_nil: true
    validates :idempotency_key, :correlation_key, uniqueness: { scope: [ :repo_id, :source_key ] }, allow_nil: true
    validate :validate_binding
    validate :validate_reports_manifest

    scope :for_commit, ->(repo, sha) { where(repo_id: repo.respond_to?(:id) ? repo.id : repo, head_sha: sha) }
    scope :latest_first, -> { order(execution_created_at: :desc, attempt: :desc, id: :desc) }
    scope :results_ready, -> { where(reports_state: 'ready') }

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

    def validate_reports_manifest
      manifest = expected_reports
      return unless manifest.is_a?(Array) && manifest.all? { |key| key.is_a?(String) }

      errors.add(:detail, :invalid, field: 'expected_reports') if manifest.uniq != manifest || manifest.any? { |key| key.blank? || key.length > 128 }
      old_manifest = detail_in_database&.fetch('expected_reports', []) || []
      if persisted? && status_in_database == 'completed' && manifest != old_manifest
        errors.add(:detail, :invalid, field: 'expected_reports')
      end
      return unless reports_state == 'ready' && manifest.any?

      ready_keys = reports.where(state: 'ready', report_key: manifest).pluck(:report_key)
      errors.add(:reports_state, :invalid) unless (manifest - ready_keys).empty?
    end
  end
end
