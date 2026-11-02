# frozen_string_literal: true

module Cicd
  # Daily (config/sidekiq_cron.yml): CI/CD delivery logs (trigger attempts
  # and callbacks) are kept for RETENTION
  class IntegrationEventCleanupJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 0

    RETENTION = 30.days
    BATCH_SIZE = 1000

    def perform
      Cicd::IntegrationEvent.where(created_at: ...RETENTION.ago).in_batches(of: BATCH_SIZE).delete_all
    end
  end
end
