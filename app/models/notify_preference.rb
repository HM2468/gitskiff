# frozen_string_literal: true

# == Schema Information
#
# Table name: notify_preferences
#
#  id         :bigint(8)        not null, primary key
#  channel    :string           not null
#  enabled    :boolean          default(TRUE), not null
#  event_key  :string           default("*"), not null
#  scope_type :string           default("global"), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  scope_id   :bigint(8)
#  user_id    :bigint(8)        not null
#
# Indexes
#
#  idx_notify_preferences_unique        (user_id,scope_type,scope_id,event_key,channel) UNIQUE
#  index_notify_preferences_on_user_id  (user_id)
#
class NotifyPreference < ActiveRecord::Base
  GLOBAL_SCOPE  = "global"
  WILDCARD_KEY  = "*"

  belongs_to :user

  validates :user_id,   presence: true
  validates :scope_type, presence: true
  validates :event_key,  presence: true
  validates :channel,    presence: true
  validates :user_id, uniqueness: {
    scope: [:scope_type, :scope_id, :event_key, :channel],
    message: "already has a preference for this scope/event/channel combination"
  }

  scope :global,         -> { where(scope_type: GLOBAL_SCOPE, scope_id: nil) }
  scope :for_event,      ->(key) { where(event_key: [key, WILDCARD_KEY]) }
  scope :for_channel,    ->(ch) { where(channel: ch) }
  scope :for_scope,      ->(type, id) { where(scope_type: type, scope_id: id) }
  scope :enabled,        -> { where(enabled: true) }

  def self.lookup(user_id:, scope_type:, scope_id:, event_key:, channel:)
    where(user_id: user_id, scope_type: scope_type, scope_id: scope_id,
          event_key: event_key, channel: channel).first
  end
end
