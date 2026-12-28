# frozen_string_literal: true

module Cicd
  # Every minute (config/sidekiq_cron.yml): ends main runs a CI stopped
  # talking about (docs/design/cicd_design.md 6.2), since webhooks get lost and a
  # crashed build never runs its post step. Ended checks never pass.
  class TimeoutSweepJob < ApplicationJob
    queue_as :common
    sidekiq_options retry: 0

    before_enqueue do
      throw :abort unless Checks::Run.table_exists? && Checks::Run.pipelines.unfinished.exists?
    rescue ActiveRecord::ConnectionNotEstablished => e
      Gitskiff::AppLogger.warn "Cicd::TimeoutSweepJob enqueue skipped: #{e.class}: #{e.message}"
      throw :abort
    end

    # Delivered, but no callback at all
    QUEUE_TIMEOUT = 10.minutes
    # Never delivered, e.g. the dispatch job was lost; retries end after
    # about 1 h 45 min
    UNDELIVERED_TIMEOUT = 3.hours
    # All checks finished but the pipeline never reported its own end
    WRAP_UP_DELAY = 5.minutes

    def perform(now = Time.current)
      return unless Checks::Run.table_exists?

      Checks::Run.pipelines.unfinished.includes(:integration_repo, :child_runs).find_each do |main|
        sweep(main, now)
      rescue StandardError => e
        Gitskiff::AppLogger.error "Cicd::TimeoutSweepJob run #{main.id}: #{e.class}: #{e.message}"
      end
    rescue ActiveRecord::ConnectionNotEstablished => e
      # A DB outage (restart, dev stack down) hits the query itself, before
      # the per-run rescue. It is transient and the next minute's cron run
      # sweeps again — with retry: 0, re-raising would just pile the tick
      # onto the dead set. Skip it and log.
      Gitskiff::AppLogger.error "Cicd::TimeoutSweepJob skipped, database unavailable: #{e.class}: #{e.message}"
    end

    private

    def sweep(main, now)
      if wrap_up?(main, now)
        RunTransitions.complete!(main)
      elsif no_response?(main, now)
        RunTransitions.finish!(main, 'timed_out', reason: 'no_response')
      elsif (main.started_at || main.dispatched_at || main.execution_created_at) < now - main.integration_repo.timeout_minutes.minutes
        RunTransitions.finish!(main, 'timed_out', reason: 'timed_out')
      end
    end

    def wrap_up?(main, now)
      children = main.child_runs
      children.any? && children.all? { |run| run.status == CheckLifecycle::COMPLETED } &&
        children.map(&:completed_at).max < now - WRAP_UP_DELAY
    end

    def no_response?(main, now)
      return false unless main.status == CheckLifecycle::QUEUED && main.last_callback_at.nil?

      main.dispatched_at ? main.dispatched_at < now - QUEUE_TIMEOUT : main.execution_created_at < now - UNDELIVERED_TIMEOUT
    end
  end
end
