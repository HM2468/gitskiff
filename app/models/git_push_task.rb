# frozen_string_literal: true

class GitPushTask < ActiveRecord::Base
  belongs_to :git_push_receipt

  def enqueue!
    job = Git::PushTaskJob.perform_later(id)
    raise IOError, 'Push task enqueue was aborted' unless job && job.successfully_enqueued?
    update_columns(enqueued_at: Time.current, last_error: nil)
  rescue => error
    update_columns(last_error: "#{error.class}: #{error.message}")
    raise
  end
end
