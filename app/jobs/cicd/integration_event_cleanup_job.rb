# frozen_string_literal: true

module Cicd
  # Daily (config/sidekiq_cron.yml): CI/CD delivery logs (trigger attempts
  # and callbacks) are kept for RETENTION
  class IntegrationEventCleanupJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 0

    RETENTION = 30.days
    BATCH_SIZE = 1000

    before_enqueue do
      throw :abort unless Cicd::IntegrationEvent.table_exists? && expired_events.exists?
    rescue ActiveRecord::ConnectionNotEstablished => e
      Gitskiff::AppLogger.warn "Cicd::IntegrationEventCleanupJob enqueue skipped: #{e.class}: #{e.message}"
      throw :abort
    end

    def perform
      return unless Cicd::IntegrationEvent.table_exists?

      expired_events.in_batches(of: BATCH_SIZE).delete_all
    rescue ActiveRecord::ConnectionNotEstablished => e
      Gitskiff::AppLogger.warn "Cicd::IntegrationEventCleanupJob skipped: #{e.class}: #{e.message}"
    end

    private

    def expired_events
      Cicd::IntegrationEvent.where(created_at: ...RETENTION.ago)
    end
  end
end
