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
#  index_notify_logs_on_notify_delivery_id  (notify_delivery_id)
#  index_notify_logs_on_status              (status)
#
class NotifyLog < ActiveRecord::Base
  belongs_to :notify_delivery

  enum :status, { success: 0, failed: 1 }

  validates :notify_delivery_id, presence: true

  scope :failed,  -> { where(status: :failed) }
  scope :recent,  -> { order(created_at: :desc) }

  def self.record_attempt(delivery)
    result = yield
    create!(
      notify_delivery:  delivery,
      status:           :success,
      http_status:      result.dig(:response, :code),
      response_body:    result.dig(:response, :body).to_s.first(5000),
      request_headers:  {},
      response_headers: {}
    )
    result
  rescue => e
    create!(
      notify_delivery:  delivery,
      status:           :failed,
      error_message:    e.message.first(2000),
      request_headers:  {},
      response_headers: {}
    )
    raise
  end
end
