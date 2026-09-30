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
#  idx_nd_inbox                        (recipient_id,inbox_mention,inbox_read,updated_at) WHERE ((channel)::text = 'database'::text)
#  idx_nd_repo                         (recipient_id,repo_id,inbox_read) WHERE ((channel)::text = 'database'::text)
#  idx_notify_delivery_channel         (channel)
#  idx_notify_delivery_event           (notify_event_id)
#  idx_notify_delivery_rcpt_type_rcpt  (recipient_type,recipient_id)
#  idx_notify_delivery_scheduled_at    (scheduled_at)
#  idx_notify_delivery_status          (status)
#  idx_notify_delivery_ttype_tid       (target_type,target_id)
#  uq_notify_delivery_idempotency_key  (idempotency_key) UNIQUE
#
class NotifyDelivery < ActiveRecord::Base
  belongs_to :notify_event
  belongs_to :recipient, polymorphic: true, optional: true
  belongs_to :target,    polymorphic: true, optional: true

  has_many :notify_logs, dependent: :destroy

  enum :status, { pending: 0, processing: 1, delivered: 2, failed: 3, skipped: 4 }

  # Open webhook delivery pages morph-refresh when a delivery is added or changes status
  after_commit :broadcast_web_hook_deliveries, on: %i[create update], if: :web_hook_status_changed?

  CHANNELS = %w[database email webhook feishu slack wechat_work dingtalk].freeze

  validates :channel,          presence: true, inclusion: { in: CHANNELS }
  validates :idempotency_key,  presence: true

  scope :by_channel,   ->(ch) { where(channel: ch) }
  scope :for_event,    ->(event) { where(notify_event_id: event.id) }
  scope :pending_send, -> { pending.where('scheduled_at IS NULL OR scheduled_at <= ?', Time.current) }

  scope :database_inbox,          ->(user) { delivered.where(channel: 'database', recipient: user) }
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

  private

  def web_hook_status_changed?
    target_type == 'WebHook' && saved_change_to_status?
  end

  # Debounced, so the pending → processing → delivered burst costs one refresh
  def broadcast_web_hook_deliveries
    Turbo::StreamsChannel.broadcast_refresh_later_to([ target, :deliveries ])
  end
end
