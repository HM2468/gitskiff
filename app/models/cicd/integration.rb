# frozen_string_literal: true

# == Schema Information
#
# Table name: cicd_integrations
#
#  id          :bigint(8)        not null, primary key
#  config      :jsonb            not null
#  enabled     :boolean          default(TRUE), not null
#  name        :string(255)      not null
#  provider    :string(32)       not null
#  scope_type  :string(16)       not null
#  created_at  :datetime         not null
#  updated_at  :datetime         not null
#  bot_user_id :bigint(8)
#  scope_id    :bigint(8)
#
# Indexes
#
#  index_cicd_integrations_on_bot_user_id              (bot_user_id)
#  index_cicd_integrations_on_scope_type_and_scope_id  (scope_type,scope_id)
#
# Foreign Keys
#
#  fk_rails_...  (bot_user_id => users.id)
#
module Cicd
  class Integration < ActiveRecord::Base
    include JsonbFields

    # Both receive the same signed trigger webhook; jenkins only changes the
    # examples and copy in the UI
    PROVIDERS = %w[webhook jenkins].freeze

    belongs_to :bot_user, class_name: 'User', optional: true
    has_many :integration_repos, class_name: 'Cicd::IntegrationRepo', foreign_key: :integration_id,
             inverse_of: :integration, dependent: :restrict_with_error
    has_many :integration_events, class_name: 'Cicd::IntegrationEvent', foreign_key: :integration_id,
             inverse_of: :integration, dependent: :restrict_with_error
    has_many :check_runs, class_name: 'Checks::Run', foreign_key: :integration_id,
             inverse_of: :integration, dependent: :restrict_with_error
    has_many :repos, -> { distinct }, through: :integration_repos

    jsonb_fields :config, Schema::CONFIG
    attr_readonly :provider, :scope_type, :scope_id

    validates :provider, inclusion: { in: PROVIDERS }
    validates :name, presence: true, length: { maximum: 255 }
    validates :scope_type, inclusion: { in: %w[team] }, on: :create
    validates :enabled, inclusion: { in: [ true, false ] }
    validate :validate_scope

    scope :enabled, -> { where(enabled: true) }

    # Where a job's trigger webhook is sent
    def trigger_url(job) = "#{base_url.to_s.chomp('/')}#{job.trigger_path}"

    def scoped_to_repo?(repo)
      scope_type == 'team' && scope_id == repo.team_id && Cicd::RepositoryAccess.team_owned?(repo)
    end

    private

    def validate_scope
      if persisted? && scope_type == 'global'
        errors.add(:scope_id, :invalid) unless scope_id.nil?
      else
        owner_class = { 'team' => Team, 'repo' => Repo }[scope_type]
        errors.add(:scope_id, :invalid) unless scope_id&.positive? && owner_class&.exists?(scope_id)
      end
    end
  end
end
