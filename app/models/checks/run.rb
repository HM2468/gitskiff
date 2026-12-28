# frozen_string_literal: true

module Checks
  class Run < ActiveRecord::Base
    include JsonbFields
    include CicdRecordValidations
    include CheckLifecycle

    # One trigger is a main run (pipeline) with one child run per check
    KINDS = %w[pipeline check].freeze
    # Conclusions a CI reports for a check that does not block (warning: Jenkins
    # UNSTABLE, passing by default, docs/design/cicd_design.md open decision 2)
    PASSING_CONCLUSIONS = %w[success neutral skipped warning].freeze
    CALLBACK_TOKEN_PREFIX = 'gsr_'

    class << self
      attr_writer :callback_token_key

      # Derives callback tokens; never stored (see #callback_token)
      def callback_token_key
        @callback_token_key ||= Rails.application.key_generator.generate_key('cicd callback token', 32)
      end

      def callback_token_digest_of(token) = Digest::SHA256.hexdigest(token)
    end

    belongs_to :repo
    belongs_to :integration, class_name: 'Cicd::Integration', optional: true, inverse_of: :check_runs
    belongs_to :integration_repo, class_name: 'Cicd::IntegrationRepo', optional: true, inverse_of: :check_runs
    belongs_to :pull_request, optional: true
    belongs_to :triggered_by, class_name: 'User', optional: true
    belongs_to :parent_run, class_name: 'Checks::Run', optional: true, inverse_of: :child_runs
    has_many :child_runs, class_name: 'Checks::Run', foreign_key: :parent_run_id,
             inverse_of: :parent_run, dependent: :restrict_with_error

    jsonb_fields :detail, Schema::RUN_DETAIL
    # external_id is not identity: the CI reports its build label (e.g.
    # gitskiff-ci#18) in a callback after the run exists
    attr_readonly :repo_id, :integration_id, :integration_repo_id, :source_key, :check_key, :kind,
                  :head_sha, :base_sha, :attempt, :idempotency_key, :execution_created_at

    source_identity
    team_cicd_repository
    same_owner :pull_request, :repo_id
    same_owner :parent_run, :repo_id
    acyclic_parent :parent_run
    validates :check_key, :name, presence: true, length: { maximum: 255 }
    validates :head_sha, format: { with: Gitskiff::Regex::GIT_OID }
    validates :base_sha, format: { with: Gitskiff::Regex::GIT_OID }, allow_nil: true
    validates :kind, inclusion: { in: KINDS }
    validates :execution_created_at, presence: true
    validates :completed_at, presence: true, if: -> { status == CheckLifecycle::COMPLETED }
    validates :ref, length: { maximum: 255 }, allow_nil: true
    validates :idempotency_key, uniqueness: { scope: [ :repo_id, :source_key ] }, allow_nil: true
    validates :callback_token_digest, format: { with: Gitskiff::Regex::SHA256_HEX }, allow_nil: true
    validate :validate_binding
    validate { errors.add(:callback_token_digest, :invalid) if callback_token_digest && kind != 'pipeline' }

    scope :for_commit, ->(repo, sha) { where(repo_id: repo.respond_to?(:id) ? repo.id : repo, head_sha: sha) }
    scope :latest_first, -> { order(execution_created_at: :desc, attempt: :desc, id: :desc) }
    scope :pipelines, -> { where(kind: 'pipeline') }
    scope :child_checks, -> { where(kind: 'check') }
    scope :unfinished, -> { where.not(status: CheckLifecycle::COMPLETED) }

    # The callback token of a main run is not stored: it is derived from a
    # random salt kept in detail, so every (re)delivery of the trigger can send
    # it again, while the database only holds the salt and the token digest.
    def assign_callback_token
      self.token_salt = SecureRandom.hex(16)
      self.callback_token_digest = self.class.callback_token_digest_of(callback_token)
    end

    # nil once revoked (main run terminal)
    def callback_token
      return if token_salt.blank? || (persisted? && callback_token_digest.nil?)

      CALLBACK_TOKEN_PREFIX + OpenSSL::HMAC.hexdigest('SHA256', self.class.callback_token_key, token_salt)
    end

    def callback_token_matches?(token)
      return false if callback_token_digest.blank? || !token.is_a?(String) || !token.start_with?(CALLBACK_TOKEN_PREFIX)

      ActiveSupport::SecurityUtils.secure_compare(self.class.callback_token_digest_of(token), callback_token_digest)
    end

    def revoke_callback_token
      self.callback_token_digest = nil
    end

    def passed? = status == CheckLifecycle::COMPLETED && PASSING_CONCLUSIONS.include?(conclusion)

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
