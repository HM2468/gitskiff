# frozen_string_literal: true

require 'test_helper'

# RepoBackups::Planner offers only repositories with something to do today.
class RepoBackups::PlannerTest < ActiveSupport::TestCase
  setup do
    setup_release_test_context
    @monday = ActiveSupport::TimeZone['UTC'].local(2026, 12, 28, 2)
  end

  teardown do
    RepoBackup.where(repo_id: @repo.id).delete_all
    teardown_release_test_context
  end

  def schedule
    RepoBackups::Schedule.new(RepoBackups::Schedule::Config.new(
      time_zone: 'UTC', window_start_hour: 1, window_end_hour: 6, full_backup_wday: 0, max_chain_days: 7))
  end

  def planner(at) = RepoBackups::Planner.new(schedule, now: at)

  def due?(at) = planner(at).due.where(repo_id: @repo.id).exists?

  def backup = RepoBackup.find_by(repo_id: @repo.id)

  test 'a repository without a recorded push is never due' do
    refute due?(@monday)
  end

  test 'a push makes the repository due until it was attempted that day' do
    RepoBackup.mark_changed(@repo, at: @monday - 1.hour)
    assert due?(@monday)

    RepoBackup.where(repo_id: @repo.id).update_all(base_backup_id: 'b', base_created_at: @monday, latest_at: @monday,
                                                    last_attempt_at: @monday + 5.minutes)
    refute due?(@monday + 10.minutes)
  end

  # A chain older than max_chain_days is rebuilt at its next change on any
  # day: how a full backup the full-backup day did not reach is made up
  test 'a change on a chain older than max_chain_days takes a full backup on another day' do
    RepoBackup.mark_changed(@repo, at: @monday - 8.days)
    RepoBackup.where(repo_id: @repo.id).update_all(base_backup_id: 'b', base_created_at: @monday - 8.days,
                                                    latest_at: @monday - 8.days)
    RepoBackup.mark_changed(@repo, at: @monday - 1.hour)

    assert due?(@monday)
    assert_equal :full, schedule.step_for(backup, storage: @repo.storages, at: @monday)
  end

  # Its chain was taken from the old storage: a moved repository is offered
  # for a full backup without a change, until that backup recorded the new one
  test 'a repository moved to another storage is due without a change' do
    storage = @repo.storages
    RepoBackup.mark_changed(@repo, at: @monday - 2.days)
    RepoBackup.where(repo_id: @repo.id).update_all(base_backup_id: 'b', base_created_at: @monday - 2.days,
                                                    latest_at: @monday - 2.days, backup_storage: storage)
    refute due?(@monday)

    Repo.where(id: @repo.id).update_all(storages: "#{storage}-2")

    assert due?(@monday)
    assert_equal :full, schedule.step_for(backup, storage: "#{storage}-2", at: @monday)
    assert_nil schedule.step_for(backup, storage:, at: @monday) # not moved: nothing to do without a change
  ensure
    Repo.where(id: @repo.id).update_all(storages: @repo.storages) if @repo
  end

  test 'a deleted repository is not due' do
    RepoBackup.mark_changed(@repo, at: @monday - 1.hour)
    RepoBackup.mark_repo_deleted(@repo.id)
    refute due?(@monday)
  end

  test 'only the full-backup day offers the checksum check' do
    assert_empty planner(@monday).unchecked.where(id: @repo.id)
    assert_includes planner(@monday - 1.day).unchecked.where(id: @repo.id), @repo
  end
end
