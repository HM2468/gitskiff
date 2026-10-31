# frozen_string_literal: true

module Cicd
  # A job: what one repository triggers on one of its team's integrations.
  # binding_key is the job name, the prefix of every check's full name
  # ("ci/lint"); external_project_id is the trigger path appended to the
  # integration's base URL (blank: the base URL itself).
  class IntegrationRepo < ActiveRecord::Base
    include JsonbFields

    # Relative to base_url: no scheme or host, may carry a query
    # (e.g. /generic-webhook-trigger/invoke?token=gitskiff-ci)
    TRIGGER_PATH = %r{\A/(?!/)\S*\z}

    belongs_to :integration, class_name: 'Cicd::Integration', inverse_of: :integration_repos
    belongs_to :repo
    has_many :check_runs, class_name: 'Checks::Run', foreign_key: :integration_repo_id,
             inverse_of: :integration_repo, dependent: :restrict_with_error

    jsonb_fields :config, Schema::REPO_CONFIG
    attr_readonly :integration_id, :repo_id, :binding_key
    alias_attribute :trigger_path, :external_project_id

    validates :binding_key, presence: true, length: { maximum: 128 }, uniqueness: { scope: [ :integration_id, :repo_id ] }
    validates :binding_key, format: { with: Schema::NAME_PATTERN }, on: :create
    validates :external_project_id, length: { maximum: 255 }, format: { with: TRIGGER_PATH }, allow_nil: true
    validates :enabled, inclusion: { in: [ true, false ] }
    validate do
      errors.add(:repo, :invalid) if integration && repo && !integration.scoped_to_repo?(repo)
    end
    validate :validate_enabled_job, if: :enabled?

    scope :enabled, -> { where(enabled: true) }

    def check_keys = Array(checks).map { |check| check['key'] }

    def check_label(key) = Array(checks).find { |check| check['key'] == key }&.dig('name').presence || key

    def full_check_name(key) = "#{binding_key}/#{key}"

    private

    # A disabled job keeps its history even when it no longer meets these
    # rules (e.g. a v7 job without checks)
    def validate_enabled_job
      keys = check_keys
      errors.add(:base, I18n.t('cicd.errors.checks')) if keys.empty? || keys.uniq.size != keys.size
      errors.add(:base, I18n.t('cicd.errors.events')) if Array(events).empty?
      if repo_id && self.class.enabled.where(repo_id:, binding_key:).where.not(id:).exists?
        errors.add(:base, I18n.t('cicd.errors.job_name_taken'))
      end
    end
  end
end
