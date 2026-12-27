# frozen_string_literal: true

require 'test_helper'

# Git::BackupRepositoryJob around the real Redis lock and slots with a
# stand-in for the Gitaly client: the window rule of scheduled jobs, the
# lock, the slot, and what a step leaves on the repository's RepoBackup.
class Git::BackupRepositoryJobTest < ActiveSupport::TestCase
  include CratosRedisTestHelper

  class FakeClient
    attr_reader :requests
    attr_accessor :backup_result, :backup_error

    def initialize
      @requests = []
      @backup_result = Object.new
    end

    def calculate_checksum
      @requests << [ :checksum ]
      'a' * 40
    end

    def backup(backup_id:, incremental:)
      @requests << [ :backup, backup_id, incremental ]
      raise backup_error if backup_error

      backup_result
    end

    def prune_backups(keep_backup_id:)
      @requests << [ :prune, keep_backup_id ]
    end
  end

  setup do
    require_cratos_redis!
    setup_release_test_context
    # A storage name no real repository has, so the slots of this case are its own
    @storage = 'itest-backup-job-storage'
    # Monday 2026-12-28, 02:00 UTC: inside the 1–6 window, the day after the full-backup day
    @monday = ActiveSupport::TimeZone['UTC'].local(2026, 12, 28, 2)
    schedule = RepoBackups::Schedule.new(RepoBackups::Schedule::Config.new(
      time_zone: 'UTC', window_start_hour: 1, window_end_hour: 6, full_backup_wday: 0, max_chain_days: 7))
    stub_singleton_method(RepoBackups::Schedule, :current) { schedule }
    @client = FakeClient.new
    client = @client
    stub_singleton_method(Gitaly::Client::RepositoryService, :new) { |_raw_repository| client }
  end

  teardown do
    restore_singleton_method(Gitaly::Client::RepositoryService, :new)
    restore_singleton_method(RepoBackups::Schedule, :current)
    RepoBackup.where(repo_id: @repo.id).delete_all
    cratos_redis.del(RepoBackups::Slots.key(@storage))
    cratos_redis.del(RepoBackups::Lock.key(@repo.id))
    teardown_release_test_context
  end

  # The job as Git::BackupRepositoriesJob queues it (holding a slot of the
  # storage), at the Monday inside the window unless told otherwise
  def run_job(mode: 'auto', scheduled: true, at: @monday + 1.hour)
    travel_to(at) { Git::BackupRepositoryJob.perform_now(@repo.id, mode, @storage, scheduled) }
  end

  def backup = RepoBackup.find_by(repo_id: @repo.id)

  def backup_requests = @client.requests.select { |request| request[0] == :backup }

  test 'a scheduled job does not start once the window has closed, and frees its slot' do
    RepoBackup.mark_changed(@repo, at: @monday)
    assert RepoBackups::Slots.take(@storage, @repo.id, 1)

    run_job(at: @monday + 9.hours)

    assert_empty @client.requests
    assert_nil backup.last_attempt_at
    assert RepoBackups::Slots.take(@storage, @repo.id, 1), 'the dropped job freed the slot of the repository'
  end

  test 'a manual job ignores the window' do
    RepoBackup.mark_changed(@repo, at: @monday)
    assert RepoBackups::Slots.take(@storage, @repo.id, 1)
    at = @monday + 9.hours

    run_job(scheduled: false, at:)

    assert_equal [ [ :backup, backup.base_backup_id, false ], [ :prune, backup.base_backup_id ] ],
                 @client.requests.drop(1)
    assert_equal 'ok', backup.last_status
    assert_equal at.utc, backup.base_created_at.utc
    assert_equal @repo.storages, backup.backup_storage
    refute RepoBackups::Slots.full?(@storage, 1), 'the ended job freed its slot'
  end

  test 'a failed step marks the repository for a full backup, which the next step takes' do
    RepoBackup.mark_changed(@repo, at: @monday)
    @client.backup_error = GRPC::Internal.new('broken chain')

    run_job

    assert_equal 'failed', backup.last_status
    assert_match(/broken chain/, backup.last_error)
    assert backup.pending_full
    refute RepoBackups::Slots.full?(@storage, 1), 'the ended job freed its slot'

    @client.backup_error = nil
    run_job(at: @monday + 1.day)

    assert_equal [ false, false ], backup_requests.map { |request| request[2] }, 'both steps were full backups'
    assert_equal 'ok', backup.last_status
    refute backup.pending_full
  end

  test 'a step Gitaly skips is recorded without marking the repository' do
    RepoBackup.mark_changed(@repo, at: @monday)
    @client.backup_result = :skipped

    run_job

    assert_equal 'skipped', backup.last_status
    assert_equal (@monday + 1.hour).utc, backup.last_attempt_at.utc
    assert_nil backup.base_backup_id
    refute backup.pending_full
  end

  test 'a job that finds the repository locked by a running job does nothing' do
    RepoBackup.mark_changed(@repo, at: @monday)
    running = RepoBackups::Lock.new(@repo.id)
    assert running.acquire

    run_job

    assert_empty @client.requests
    assert_nil backup.last_attempt_at
    assert running.renew!, 'the running job still holds its lock'
  ensure
    running&.release
  end
end
