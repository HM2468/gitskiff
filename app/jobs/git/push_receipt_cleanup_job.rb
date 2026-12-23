# frozen_string_literal: true

module Git
  # Daily (config/sidekiq_cron.yml): push receipts that ended — processed,
  # discarded (the repository was deleted, or no post-receive callback ever
  # came: RecoverPushesJob) and missing_pre_receive — are kept RETENTION, the
  # investigation docs/post_receive.md asks for, then deleted with their
  # tasks. Pending and prepared receipts are RecoverPushesJob's and stay.
  class PushReceiptCleanupJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 0

    RETENTION = 30.days
    BATCH_SIZE = 1000
    FINAL_STATUSES = %w[processed discarded missing_pre_receive].freeze

    before_enqueue do
      throw :abort unless GitPushReceipt.table_exists? && expired_receipts.exists?
    rescue ActiveRecord::ConnectionNotEstablished => e
      Gitskiff::AppLogger.warn "Git::PushReceiptCleanupJob enqueue skipped: #{e.class}: #{e.message}"
      throw :abort
    end

    def perform
      return unless GitPushReceipt.table_exists?

      expired_receipts.in_batches(of: BATCH_SIZE) do |batch|
        ids = batch.ids
        GitPushTask.where(git_push_receipt_id: ids).delete_all
        GitPushReceipt.where(id: ids).delete_all
      end
    rescue ActiveRecord::ConnectionNotEstablished => e
      Gitskiff::AppLogger.warn "Git::PushReceiptCleanupJob skipped: #{e.class}: #{e.message}"
    end

    private

    def expired_receipts
      GitPushReceipt.where(status: FINAL_STATUSES).where(created_at: ...RETENTION.ago)
    end
  end
end
