# frozen_string_literal: true

# == Schema Information
#
# Table name: notify_routes
#
#  id                    :bigint(8)        not null, primary key
#  config                :jsonb            not null
#  enabled               :boolean          default(TRUE), not null
#  event_key             :string           not null
#  created_at            :datetime         not null
#  updated_at            :datetime         not null
#  notify_integration_id :bigint(8)        not null
#
# Indexes
#
#  idx_notify_routes_unique                      (notify_integration_id,event_key) UNIQUE
#  index_notify_routes_on_notify_integration_id  (notify_integration_id)
#
class NotifyRoute < ActiveRecord::Base
  belongs_to :notify_integration

  validates :event_key,            presence: true
  validates :notify_integration_id, presence: true
  validates :event_key, uniqueness: {
    scope: :notify_integration_id,
    message: 'already routed to this integration'
  }

  scope :enabled,     -> { where(enabled: true) }
  scope :for_event,   ->(key) { where(event_key: key) }
end
