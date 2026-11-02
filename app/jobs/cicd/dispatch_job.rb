# frozen_string_literal: true

module Cicd
  # Delivers one attempt of a main run's trigger webhook; Cicd::Dispatch
  # schedules the next attempt itself, so Sidekiq never retries
  class DispatchJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 0

    # Runs are created inside a transaction; deliver only committed ones
    self.enqueue_after_transaction_commit = true

    def perform(main_run_id, attempt = 1, manual = false)
      main = Checks::Run.pipelines.find_by(id: main_run_id)
      Cicd::Dispatch.call(main, attempt:, manual:) if main&.integration
    end
  end
end
