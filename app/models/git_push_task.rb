# frozen_string_literal: true

# == Schema Information
#
# Table name: git_push_tasks
#
#  id                  :bigint(8)        not null, primary key
#  completed_at        :datetime
#  enqueued_at         :datetime
#  last_error          :text
#  payload             :jsonb            not null
#  task_key            :string           not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  git_push_receipt_id :bigint(8)        not null
#
# Indexes
#
#  idx_git_push_tasks_key                                (git_push_receipt_id,task_key) UNIQUE
#  index_git_push_tasks_on_completed_at_and_enqueued_at  (completed_at,enqueued_at)
#  index_git_push_tasks_on_git_push_receipt_id           (git_push_receipt_id)
#
# Foreign Keys
#
#  fk_rails_...  (git_push_receipt_id => git_push_receipts.id)
#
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
