# frozen_string_literal: true

# == Schema Information
#
# Table name: notify_logs
#
#  id                 :bigint(8)        not null, primary key
#  error_message      :text
#  http_status        :integer
#  request_headers    :jsonb            not null
#  response_body      :text
#  response_headers   :jsonb            not null
#  status             :integer          default("success"), not null
#  created_at         :datetime         not null
#  updated_at         :datetime         not null
#  notify_delivery_id :bigint(8)        not null
#
# Indexes
#
#  idx_notify_logs_delivery  (notify_delivery_id)
#  idx_notify_logs_status    (status)
#
class NotifyLog < ActiveRecord::Base
  belongs_to :notify_delivery

  enum :status, { success: 0, failed: 1 }

  validates :notify_delivery_id, presence: true

  scope :recent, -> { order(created_at: :desc) }
end
