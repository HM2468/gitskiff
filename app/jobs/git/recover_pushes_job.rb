# frozen_string_literal: true

class Git::RecoverPushesJob < ApplicationJob
  queue_as :common

  # /allowed prepares the receipt, /post_receive turns it pending. One still
  # prepared after this never saw its post-receive (the push failed after the
  # hooks, the client went away, the callback was lost). Nothing records which
  # refs, if any, succeeded, so it is never replayed (docs/post_receive.md):
  # it ends as discarded instead of staying prepared forever.
  PREPARED_TIMEOUT = 1.hour

  def perform
    cutoff = 10.minutes.ago
    GitPushReceipt.where(status: 'pending').where('enqueued_at IS NULL OR enqueued_at < ?', cutoff).find_each do |receipt|
      receipt.enqueue!
    rescue => error
      Rails.logger.error("Push recovery #{receipt.id}: #{error.message}")
    end
    GitPushReceipt.where(status: 'prepared').where(created_at: ...PREPARED_TIMEOUT.ago)
                  .update_all(status: 'discarded', processed_at: Time.current, last_error: 'No post-receive callback', updated_at: Time.current)
    GitPushTask.where(completed_at: nil).where('enqueued_at IS NULL OR enqueued_at < ?', cutoff).find_each do |task|
      task.enqueue!
    rescue => error
      Rails.logger.error("Push task recovery #{task.id}: #{error.message}")
    end
  end
end
