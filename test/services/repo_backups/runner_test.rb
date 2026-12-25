# frozen_string_literal: true

require 'test_helper'

# RepoBackups::Runner against a stand-in Gitaly client: which step it takes,
# what it records, and that a full backup prunes down to its own chain.
class RepoBackups::RunnerTest < ActiveSupport::TestCase
  class FakeClient
    attr_reader :calls
    attr_accessor :checksum, :checksum_error, :backup_result, :backup_error

    def initialize
      @calls = []
      @checksum = 'a' * 40
      @backup_result = Object.new
    end

    def calculate_checksum
      @calls << [ :checksum ]
      raise checksum_error if checksum_error

      checksum
    end

    def backup(backup_id:, incremental:)
      @calls << [ :backup, backup_id, incremental ]
      raise backup_error if backup_error

      backup_result
    end

    def prune_backups(keep_backup_id:) = @calls << [ :prune, keep_backup_id ]
  end

  class FakeLock
    def renew! = true
  end

  setup do
    setup_release_test_context
    @client = FakeClient.new
    @sunday = ActiveSupport::TimeZone['UTC'].local(2026, 12, 27, 2)
    @monday = @sunday + 1.day
  end

  teardown do
    RepoBackup.where(repo_id: @repo.id).delete_all
    teardown_release_test_context
  end

  def schedule
    RepoBackups::Schedule.new(RepoBackups::Schedule::Config.new(
      time_zone: 'UTC', window_start_hour: 1, window_end_hour: 6, full_backup_wday: 0, max_chain_days: 7))
  end

  def run_step(mode: 'auto', at: @monday)
    RepoBackups::Runner.new(@repo, lock: FakeLock.new, mode:, schedule:, client: @client, now: at).call
  end

  def backup = RepoBackup.find_by(repo_id: @repo.id)

  test 'the first backup of a changed repository is full and prunes to its own chain' do
    RepoBackup.mark_changed(@repo, at: @monday - 1.hour)

    assert_equal :full, run_step
    id = @monday.utc.strftime('%Y%m%dT%H%M%SZ')
    assert_equal [ [ :checksum ], [ :backup, id, false ], [ :prune, id ] ], @client.calls
    assert_equal id, backup.base_backup_id
    assert_equal 'ok', backup.last_status
    assert_equal 'a' * 40, backup.backed_up_checksum
    assert_equal 1, backup.steps
    refute backup.pending_full
  end

  test 'a change after the last backup takes an increment, no change takes nothing' do
    RepoBackup.mark_changed(@repo, at: @sunday - 1.hour)
    run_step(at: @sunday)
    @client.calls.clear

    assert_nil run_step(at: @monday)
    assert_empty @client.calls

    RepoBackup.mark_changed(@repo, at: @monday - 30.minutes)
    assert_equal :incremental, run_step(at: @monday)
    assert_equal [ :backup, @monday.utc.strftime('%Y%m%dT%H%M%SZ'), true ], @client.calls.second
    assert_equal 2, backup.steps
  end

  test 'a failed increment asks for a full backup next time' do
    RepoBackup.mark_changed(@repo, at: @sunday - 1.hour)
    run_step(at: @sunday)
    RepoBackup.mark_changed(@repo, at: @monday - 30.minutes)
    @client.backup_error = GRPC::Internal.new('broken chain')

    assert_nil run_step(at: @monday)
    assert_equal 'failed', backup.last_status
    assert backup.pending_full
    assert_includes backup.last_error, 'broken chain'
  end

  test 'an empty repository is recorded as skipped' do
    RepoBackup.mark_changed(@repo, at: @monday - 1.hour)
    @client.backup_result = :skipped

    assert_equal :skipped, run_step
    assert_equal 'skipped', backup.last_status
    assert_nil backup.base_backup_id
  end

  test 'the checksum check takes a full backup only when the repository changed unseen' do
    @client.checksum = RepoBackups::Runner::ZERO_CHECKSUM
    assert_nil run_step(mode: 'check', at: @sunday)
    assert backup.checked_at
    assert_nil backup.changed_at

    @client.checksum = 'b' * 40
    assert_equal :full, run_step(mode: 'check', at: @sunday + 1.minute)
    assert backup.changed_at
    assert_equal 'b' * 40, backup.backed_up_checksum

    @client.calls.clear
    assert_nil run_step(mode: 'check', at: @sunday + 2.minutes)
    assert_equal [ [ :checksum ] ], @client.calls
  end

  # A check that cannot run must not come back every ten minutes of the
  # window, nor say anything about the chain
  test 'a failing checksum check counts as today\'s check and leaves the chain alone' do
    RepoBackup.mark_changed(@repo, at: @sunday - 1.hour)
    run_step(at: @sunday)
    @client.checksum_error = GRPC::Internal.new('gitaly unreachable')

    assert_nil run_step(mode: 'check', at: @sunday + 1.minute)

    assert_equal 'ok', backup.last_status
    refute backup.pending_full
    assert_equal (@sunday + 1.minute).to_i, backup.checked_at.to_i
    assert_includes backup.last_error, 'gitaly unreachable'
    assert_empty RepoBackups::Planner.new(schedule, now: @sunday + 2.minutes).unchecked.where(id: @repo.id)
  end
end
