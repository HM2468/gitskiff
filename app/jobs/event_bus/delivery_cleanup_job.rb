# frozen_string_literal: true

module EventBus
  # Daily retention sweep of everything outside the inbox (InboxCleanupJob owns
  # that): email / webhook / IM deliveries with their HTTP logs, then the events
  # no delivery refers to any more. Threshold in SystemSetting :retention
  # (default from settings.yml gitskiff.notify.delivery_retention_days).
  class DeliveryCleanupJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 0

    BATCH_SIZE = 1000

    def perform
      before = SystemSetting.get(:retention, :notify_delivery_days).days.ago

      NotifyDelivery.where.not(channel: 'database').where(created_at: ...before)
                    .in_batches(of: BATCH_SIZE) do |batch|
        ids = batch.ids
        NotifyLog.where(notify_delivery_id: ids).delete_all
        NotifyDelivery.where(id: ids).delete_all
      end

      NotifyEvent.where(created_at: ...before)
                 .where.not(NotifyDelivery.where('notify_deliveries.notify_event_id = notify_events.id').arel.exists)
                 .in_batches(of: BATCH_SIZE).delete_all
    end
  end
end
