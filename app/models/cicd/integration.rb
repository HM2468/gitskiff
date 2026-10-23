# frozen_string_literal: true

module Cicd
  class Integration < ActiveRecord::Base
    include JsonbFields

    belongs_to :bot_user, class_name: 'User', optional: true
    has_many :integration_repos, class_name: 'Cicd::IntegrationRepo', foreign_key: :integration_id,
             inverse_of: :integration, dependent: :restrict_with_error
    has_many :integration_events, class_name: 'Cicd::IntegrationEvent', foreign_key: :integration_id,
             inverse_of: :integration, dependent: :restrict_with_error
    has_many :check_runs, class_name: 'Checks::Run', foreign_key: :integration_id,
             inverse_of: :integration, dependent: :restrict_with_error
    has_many :deployments, class_name: 'Deployment', foreign_key: :integration_id, dependent: :restrict_with_error
    has_many :repos, -> { distinct }, through: :integration_repos

    jsonb_fields :config, Schema::CONFIG
    attr_readonly :provider, :scope_type, :scope_id

    validates :provider, presence: true, length: { maximum: 32 }
    validates :name, presence: true, length: { maximum: 255 }
    validates :scope_type, inclusion: { in: %w[global team repo] }
    validates :enabled, inclusion: { in: [ true, false ] }
    validates :inbound_token, presence: true, length: { maximum: 64 }, uniqueness: true
    validate :validate_scope
    before_validation :generate_inbound_token, on: :create

    scope :enabled, -> { where(enabled: true) }

    def scoped_to_repo?(repo)
      scope_type == 'global' || (scope_type == 'repo' && scope_id == repo.id) ||
        (scope_type == 'team' && scope_id == repo.team_id)
    end

    private

    def generate_inbound_token
      self.inbound_token ||= SecureRandom.hex(32)
    end

    def validate_scope
      if scope_type == 'global'
        errors.add(:scope_id, :invalid) unless scope_id.nil?
      else
        owner_class = { 'team' => Team, 'repo' => Repo }[scope_type]
        errors.add(:scope_id, :invalid) unless scope_id&.positive? && owner_class&.exists?(scope_id)
      end
    end
  end
end
