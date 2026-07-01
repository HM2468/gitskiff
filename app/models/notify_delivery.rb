# frozen_string_literal: true

# == Schema Information
#
# Table name: notify_deliveries
#
#  id              :bigint(8)        not null, primary key
#  attempts_count  :integer          default(0), not null
#  channel         :string           not null
#  delivered_at    :datetime
#  idempotency_key :string           not null
#  inbox_direct    :boolean          default(FALSE), not null
#  inbox_mention   :boolean          default(FALSE), not null
#  inbox_muted     :boolean          default(FALSE), not null
#  inbox_read      :boolean          default(FALSE), not null
#  last_error      :text
#  payload         :jsonb            not null
#  recipient_type  :string
#  scheduled_at    :datetime
#  status          :integer          default("pending"), not null
#  target_type     :string
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  notify_event_id :bigint(8)        not null
#  recipient_id    :bigint(8)
#  repo_id         :bigint(8)
#  target_id       :bigint(8)
#
# Indexes
#
#  idx_nd_inbox                                                (recipient_id,inbox_mention,inbox_read,updated_at) WHERE ((channel)::text = 'database'::text)
#  idx_nd_repo                                                 (recipient_id,repo_id,inbox_read) WHERE ((channel)::text = 'database'::text)
#  index_notify_deliveries_on_channel                          (channel)
#  index_notify_deliveries_on_idempotency_key                  (idempotency_key) UNIQUE
#  index_notify_deliveries_on_notify_event_id                  (notify_event_id)
#  index_notify_deliveries_on_recipient_type_and_recipient_id  (recipient_type,recipient_id)
#  index_notify_deliveries_on_scheduled_at                     (scheduled_at)
#  index_notify_deliveries_on_status                           (status)
#  index_notify_deliveries_on_target_type_and_target_id        (target_type,target_id)
#
class NotifyDelivery < ActiveRecord::Base
  belongs_to :notify_event
  belongs_to :recipient, polymorphic: true, optional: true
  belongs_to :target,    polymorphic: true, optional: true

  has_many :notify_logs, dependent: :destroy

  enum :status, { pending: 0, processing: 1, delivered: 2, failed: 3, skipped: 4 }

  CHANNELS = %w[database email webhook feishu slack wechat_work dingtalk].freeze

  validates :channel,          presence: true, inclusion: { in: CHANNELS }
  validates :idempotency_key,  presence: true

  scope :by_channel,   ->(ch) { where(channel: ch) }
  scope :for_event,    ->(event) { where(notify_event_id: event.id) }
  scope :pending_send, -> { pending.where('scheduled_at IS NULL OR scheduled_at <= ?', Time.current) }

  scope :database_inbox,          ->(user) { where(channel: 'database', recipient: user) }
  scope :inbox_unread,            -> { where(inbox_read: false) }
  scope :inbox_mentions,          -> { where(inbox_mention: true) }
  scope :inbox_events,            -> { where(inbox_mention: false) }
  scope :inbox_direct_only,       -> { where(inbox_direct: true) }
  scope :inbox_unread_and_recent, -> { order(inbox_read: :asc, updated_at: :desc) }

  def delivered?
    status == 'delivered'
  end

  def processing!
    update!(status: :processing)
  end

  def mark_failed!(error)
    update!(
      status: :failed,
      last_error: error.message.first(2000),
      attempts_count: attempts_count + 1
    )
  end
end
