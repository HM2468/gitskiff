# frozen_string_literal: true

# == Schema Information
#
# Table name: notify_events
#
#  id           :bigint(8)        not null, primary key
#  actor_type   :string
#  event_key    :string           not null
#  metadata     :jsonb            not null
#  snapshot     :jsonb
#  occurred_at  :datetime         not null
#  status       :integer          default("pending"), not null
#  subject_type :string
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  actor_id     :bigint(8)
#  repo_id      :bigint(8)
#  sprint_id    :bigint(8)
#  subject_id   :string
#  team_id      :bigint(8)
#
# Indexes
#
#  idx_notify_event_actor_type_actor  (actor_type,actor_id)
#  idx_notify_event_event_key         (event_key)
#  idx_notify_event_occurred_at       (occurred_at)
#  idx_notify_event_repo              (repo_id)
#  idx_notify_event_subj_type_subj    (subject_type,subject_id)
#  idx_notify_event_team              (team_id)
#
class NotifyEvent < ActiveRecord::Base
  belongs_to :actor,   polymorphic: true, optional: true
  belongs_to :subject, polymorphic: true, optional: true
  belongs_to :team,    optional: true
  belongs_to :sprint,  optional: true
  belongs_to :repo,    optional: true

  has_many :notify_deliveries, dependent: :destroy

  enum :status, { pending: 0, processing: 1, completed: 2, failed: 3 }

  validates :event_key,   presence: true
  validates :occurred_at, presence: true

  scope :by_event_key, ->(key) { where(event_key: key) }
  scope :for_team,     ->(team) { where(team_id: team.id) }
  scope :recent,       -> { order(occurred_at: :desc) }
end
