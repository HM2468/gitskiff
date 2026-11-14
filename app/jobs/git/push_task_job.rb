# frozen_string_literal: true

class Git::PushTaskJob < ApplicationJob
  queue_as :post_receive
  sidekiq_options retry: 5

  def perform(task_id)
    task = GitPushTask.find(task_id)
    task.with_lock do
      return if task.completed_at
      ActiveJob::Base.deserialize(task.payload).perform_now
      task.update!(completed_at: Time.current, last_error: nil)
    end
  rescue => error
    task&.update_columns(last_error: "#{error.class}: #{error.message}")
    raise
  end
end
