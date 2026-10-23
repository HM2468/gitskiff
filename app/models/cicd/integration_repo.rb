# frozen_string_literal: true

module Cicd
  class IntegrationRepo < ActiveRecord::Base
    include JsonbFields

    belongs_to :integration, class_name: 'Cicd::Integration', inverse_of: :integration_repos
    belongs_to :repo
    has_many :check_runs, class_name: 'Checks::Run', foreign_key: :integration_repo_id,
             inverse_of: :integration_repo, dependent: :restrict_with_error

    jsonb_fields :config, Schema::REPO_CONFIG
    attr_readonly :integration_id, :repo_id, :binding_key

    validates :binding_key, presence: true, length: { maximum: 128 }, uniqueness: { scope: [ :integration_id, :repo_id ] }
    validates :external_project_id, length: { maximum: 255 }, uniqueness: { scope: :integration_id }, allow_nil: true
    validates :external_project_id, format: { with: /\S/ }, allow_nil: true
    validates :enabled, inclusion: { in: [ true, false ] }
    validate do
      errors.add(:repo, :invalid) if integration && repo && !integration.scoped_to_repo?(repo)
    end

    scope :enabled, -> { where(enabled: true) }
  end
end
