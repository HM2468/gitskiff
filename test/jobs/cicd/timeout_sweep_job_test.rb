# frozen_string_literal: true

require 'test_helper'

class Cicd::TimeoutSweepJobTest < ActiveSupport::TestCase
  test 'cron jobs skip enqueue when there is no CI work' do
    assert_not Checks::Run.pipelines.unfinished.exists?
    assert_not Cicd::IntegrationEvent.where(created_at: ...Cicd::IntegrationEventCleanupJob::RETENTION.ago).exists?

    assert_equal false, Cicd::TimeoutSweepJob.perform_later
    assert_equal false, Cicd::IntegrationEventCleanupJob.perform_later
  end

  test 'a database outage skips the tick instead of dying' do
    # retry: 0 sends any raise straight to the Sidekiq dead set; a transient
    # DB outage must not — the next minute's cron run sweeps again.
    # minitest 6 ships no Object#stub, so shadow the scope and restore it.
    original = Checks::Run.method(:pipelines)
    Checks::Run.define_singleton_method(:pipelines) do
      raise ActiveRecord::DatabaseConnectionError, 'db unreachable'
    end

    assert_nothing_raised { Cicd::TimeoutSweepJob.perform_now }
  ensure
    Checks::Run.define_singleton_method(:pipelines, original)
  end
end
