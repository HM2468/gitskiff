# frozen_string_literal: true

# == Schema Information
#
# Table name: notify_events
#
#  id           :bigint(8)        not null, primary key
#  actor_type   :string
#  event_key    :string           not null
#  metadata     :jsonb            not null
#  occurred_at  :datetime         not null
#  status       :integer          default("pending"), not null
#  subject_type :string
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  actor_id     :bigint(8)
#  sprint_id    :bigint(8)
#  subject_id   :string
#  team_id      :bigint(8)
#
# Indexes
#
#  index_notify_events_on_actor_type_and_actor_id      (actor_type,actor_id)
#  index_notify_events_on_event_key                    (event_key)
#  index_notify_events_on_occurred_at                  (occurred_at)
#  index_notify_events_on_subject_type_and_subject_id  (subject_type,subject_id)
#  index_notify_events_on_team_id                      (team_id)
#
class NotifyEvent < ActiveRecord::Base
  belongs_to :actor,   polymorphic: true, optional: true
  belongs_to :subject, polymorphic: true, optional: true
  belongs_to :team,    optional: true

  has_many :notify_deliveries, dependent: :destroy

  enum :status, { pending: 0, processing: 1, completed: 2, failed: 3 }

  validates :event_key,   presence: true
  validates :occurred_at, presence: true

  scope :by_event_key, ->(key) { where(event_key: key) }
  scope :for_team,     ->(team) { where(team_id: team.id) }
  scope :recent,       -> { order(occurred_at: :desc) }
end
