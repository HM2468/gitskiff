# frozen_string_literal: true

class Git::RecoverPushesJob < ApplicationJob
  queue_as :common

  def perform
    cutoff = 10.minutes.ago
    GitPushReceipt.where(status: 'pending').where('enqueued_at IS NULL OR enqueued_at < ?', cutoff).find_each do |receipt|
      receipt.enqueue!
    rescue => error
      Rails.logger.error("Push recovery #{receipt.id}: #{error.message}")
    end
    GitPushTask.where(completed_at: nil).where('enqueued_at IS NULL OR enqueued_at < ?', cutoff).find_each do |task|
      task.enqueue!
    rescue => error
      Rails.logger.error("Push task recovery #{task.id}: #{error.message}")
    end
  end
end
