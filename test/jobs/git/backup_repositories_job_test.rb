# frozen_string_literal: true

require 'test_helper'

# Git::BackupRepositoriesJob, the cron tick of the backup window: what it
# queues — the due repositories up to the free slots of their storage, the
# full-backup day's checks, the day-after restore drill — and what it leaves
# alone. The planner's own rules are covered by RepoBackups::PlannerTest.
class Git::BackupRepositoriesJobTest < ActiveSupport::TestCase
  include CratosRedisTestHelper

  setup do
    require_cratos_redis!
    setup_release_test_context
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    # Sunday 2026-12-27 and the Monday after, 02:00 UTC: inside the 1–6 window
    @sunday = ActiveSupport::TimeZone['UTC'].local(2026, 12, 27, 2)
    @monday = @sunday + 1.day
    @schedule = RepoBackups::Schedule.new(RepoBackups::Schedule::Config.new(
      time_zone: 'UTC', window_start_hour: 1, window_end_hour: 6, full_backup_wday: 0, max_chain_days: 7))
    # What the case answers for the repo_backup settings, read by the job
    @settings = { enabled: true, capacity: 1 }
    @extra = []
    # The case's repositories sit on a storage of their own, so no other
    # repository's slot is counted and no real slot is taken
    @storage = "itest-backup-tick-#{SecureRandom.hex(4)}"
    Repo.where(id: @repo.id).update_all(storages: @storage)
    schedule = @schedule
    settings = @settings
    stub_singleton_method(RepoBackups::Schedule, :current) { schedule }
    stub_singleton_method(SystemSetting, :enabled?) { |key| key == :repo_backup && settings[:enabled] }
    stub_singleton_method(SystemSetting, :get) { |_section, field| field == :concurrency_per_storage ? settings[:capacity] : nil }
    cratos_redis.del(drill_key)
  end

  teardown do
    restore_singleton_method(SystemSetting, :get)
    restore_singleton_method(SystemSetting, :enabled?)
    restore_singleton_method(RepoBackups::Schedule, :current)
    # The full-backup day's checks reach every repository of the database:
    # give back the slots the ticks took for them on their real storages
    ActiveJob::Base.queue_adapter.enqueued_jobs.each do |job|
      next unless job[:job] == Git::BackupRepositoryJob

      cratos_redis.zrem(RepoBackups::Slots.key(job[:args][2]), job[:args][0].to_s)
    end
    ActiveJob::Base.queue_adapter = @adapter if @adapter
    RepoBackup.where(repo_id: [ @repo.id, *@extra.map(&:id) ]).delete_all
    Repo.where(id: @extra.map(&:id)).delete_all
    cratos_redis.del(RepoBackups::Slots.key(@storage))
    cratos_redis.del(drill_key)
    teardown_release_test_context
  end

  # One run of the cron job at time
  def tick(at)
    travel_to(at) { Git::BackupRepositoriesJob.perform_now }
  end

  # The Git::BackupRepositoryJob queued for the given repositories so far:
  # [ repo id, mode, storage, scheduled ] in queueing order
  def queued_for(*repos)
    ids = repos.map(&:id)
    ActiveJob::Base.queue_adapter.enqueued_jobs.filter_map do |job|
      job[:args] if job[:job] == Git::BackupRepositoryJob && ids.include?(job[:args].first)
    end
  end

  def drills
    ActiveJob::Base.queue_adapter.enqueued_jobs.count { |job| job[:job] == Git::VerifyRepoBackupsJob }
  end

  # The Redis key that marks the Monday's restore drill as queued
  def drill_key = "repo-backup:verified:#{@schedule.day_start(@monday).to_date}"

  def extra_repo
    repo = Repo.create!(name: "backup-tick-#{SecureRandom.hex(4)}", path: "backup-tick-#{SecureRandom.hex(4)}",
                        namespace_id: @user.namespace.id, creator_id: @user.id, visibility: 'public')
    repo.update_columns(storages: @storage)
    @extra << repo
    repo
  end

  test 'nothing is queued while backups are switched off, nor outside the window' do
    RepoBackup.mark_changed(@repo, at: @monday)

    @settings[:enabled] = false
    tick(@monday)
    @settings[:enabled] = true
    tick(@monday + 9.hours)

    assert_empty ActiveJob::Base.queue_adapter.enqueued_jobs
  end

  test 'a tick queues the due repositories up to the free slots of their storage, pending full backups first' do
    plain = extra_repo
    pending = extra_repo
    RepoBackup.mark_changed(plain, at: @monday - 2.hours)
    RepoBackup.mark_changed(pending, at: @monday - 1.hour)
    RepoBackup.where(repo_id: pending.id).update_all(pending_full: true)
    @settings[:capacity] = 1

    tick(@monday)

    assert_equal [ [ pending.id, 'auto', @storage, true ] ], queued_for(plain, pending)
    assert RepoBackups::Slots.full?(@storage, 1)

    # Later ticks do not queue a repository that still holds its slot, nor one
    # when the storage is full
    tick(@monday + 10.minutes)
    assert_equal 1, queued_for(plain, pending).size

    # Once a job ended and freed its slot the next repository is taken; the
    # attempted one is left alone for the day
    RepoBackups::Slots.release(@storage, pending.id)
    RepoBackup.where(repo_id: pending.id).update_all(last_attempt_at: @monday + 10.minutes)
    tick(@monday + 20.minutes)

    assert_equal [ [ pending.id, 'auto', @storage, true ], [ plain.id, 'auto', @storage, true ] ], queued_for(plain, pending)
  end

  test 'the capacity counts per storage' do
    first = extra_repo
    second = extra_repo
    other = extra_repo
    other.update_columns(storages: "#{@storage}-b")
    RepoBackup.mark_changed(first, at: @monday - 2.hours)
    RepoBackup.mark_changed(second, at: @monday - 1.hour)
    RepoBackup.mark_changed(other, at: @monday)
    @settings[:capacity] = 1

    tick(@monday)

    assert_equal [ [ first.id, 'auto', @storage, true ] ], queued_for(first, second)
    assert_equal [ [ other.id, 'auto', "#{@storage}-b", true ] ], queued_for(other)
  ensure
    cratos_redis.del(RepoBackups::Slots.key("#{@storage}-b"))
  end

  test 'on the full-backup day the repositories without a recorded change are queued for the checksum check' do
    tick(@sunday)

    assert_equal [ [ @repo.id, 'check', @storage, true ] ], queued_for(@repo)
  end

  test 'on another day a repository without a recorded change is left alone' do
    tick(@monday)

    assert_empty queued_for(@repo)
  end

  test 'on the day after the full-backup day the restore drill is queued once' do
    tick(@monday)
    tick(@monday + 10.minutes)

    assert_equal 1, drills
  end

  test 'the restore drill is not queued on the full-backup day' do
    tick(@sunday)

    assert_equal 0, drills
  end
end
