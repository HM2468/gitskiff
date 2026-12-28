# frozen_string_literal: true

class Git::RecoverPushesJob < ApplicationJob
  queue_as :common

  # /allowed prepares the receipt, /post_receive turns it pending. One still
  # prepared after this never saw its post-receive (the push failed after the
  # hooks, the client went away, the callback was lost). Nothing records which
  # refs, if any, succeeded, so it is never replayed (docs/git/post_receive.md):
  # it ends as discarded instead of staying prepared forever
  # (GitPushReceipt.discard_prepared_older_than!).
  PREPARED_TIMEOUT = 1.hour

  def perform
    cutoff = 10.minutes.ago
    GitPushReceipt.pending.where('enqueued_at IS NULL OR enqueued_at < ?', cutoff).find_each do |receipt|
      receipt.enqueue!
    rescue => error
      Rails.logger.error("Push recovery #{receipt.id}: #{error.message}")
    end
    GitPushReceipt.discard_prepared_older_than!(PREPARED_TIMEOUT, reason: 'No post-receive callback')
    GitPushTask.where(completed_at: nil).where('enqueued_at IS NULL OR enqueued_at < ?', cutoff).find_each do |task|
      task.enqueue!
    rescue => error
      Rails.logger.error("Push task recovery #{task.id}: #{error.message}")
    end
  end
end
