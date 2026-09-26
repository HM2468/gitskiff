# frozen_string_literal: true

module EventBus
  # Daily retention sweep of the in-app inbox (thresholds in settings.yml
  # gitskiff.inbox). Merged/skipped database rows are dropped on the read
  # threshold since they are never shown.
  class InboxCleanupJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 0

    BATCH_SIZE = 1000

    def perform
      config      = Settings.gitskiff.inbox
      read_before = config.read_retention_days.to_i.days.ago
      inbox       = NotifyDelivery.by_channel('database')

      purge inbox.delivered.where(inbox_read: true).where(delivered_at: ...read_before)
      purge inbox.delivered.inbox_unread.where(delivered_at: ...config.unread_retention_days.to_i.days.ago)
      purge inbox.where.not(status: :delivered).where(created_at: ...read_before)
    end

    private

    def purge(scope)
      scope.in_batches(of: BATCH_SIZE).delete_all
    end
  end
end
