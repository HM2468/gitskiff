# frozen_string_literal: true

# == Schema Information
#
# Table name: notify_integrations
#
#  id                    :bigint(8)        not null, primary key
#  config                :jsonb            not null
#  enabled               :boolean          default(TRUE), not null
#  encrypted_credentials :jsonb            not null
#  name                  :string           not null
#  provider              :string           not null
#  created_at            :datetime         not null
#  updated_at            :datetime         not null
#  created_by_id         :bigint(8)
#  team_id               :bigint(8)        not null
#
# Indexes
#
#  index_notify_integrations_on_team_id               (team_id)
#  index_notify_integrations_on_team_id_and_provider  (team_id,provider)
#
class NotifyIntegration < ActiveRecord::Base
  PROVIDERS = %w[feishu slack wechat_work dingtalk].freeze

  belongs_to :team
  belongs_to :created_by, class_name: 'User', optional: true

  has_many :notify_routes, dependent: :destroy

  validates :provider, presence: true, inclusion: { in: PROVIDERS }
  validates :name,     presence: true
  validates :team_id,  presence: true

  scope :enabled,      -> { where(enabled: true) }
  scope :by_provider,  ->(p) { where(provider: p) }
  scope :for_team,     ->(team) { where(team_id: team.id) }
end
