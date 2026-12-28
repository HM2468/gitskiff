# frozen_string_literal: true

# Standalone: ruby -Itest test/services/repo_backups/schedule_test.rb (no application boot).
# RepoBackups::Schedule decides when the backup window is open and which step
# one repository needs (docs/git/repository_ha.md, the backup plan's section 3).
# Under `bin/rails test` the application boots before any of its files is required
# by path, whatever order the test files load in
require 'test_helper' if defined?(Rails::TestUnit)
require 'minitest/autorun'
require 'active_support/all'
require_relative '../../../app/services/repo_backups/schedule'

class RepoBackupsScheduleTest < Minitest::Test
  # The RepoBackup attributes the schedule reads
  Backup = Struct.new(:base_backup_id, :base_created_at, :latest_at, :changed_at, :pending_full, :backup_storage,
                      keyword_init: true) do
    def changed_since?(time) = changed_at.present? && (time.nil? || changed_at > time)
  end

  ZONE = 'Asia/Shanghai'

  def schedule(**overrides)
    config = { time_zone: ZONE, window_start_hour: 1, window_end_hour: 6, full_backup_wday: 0, max_chain_days: 7 }
    RepoBackups::Schedule.new(RepoBackups::Schedule::Config.new(**config.merge(overrides)))
  end

  # 2026-12-27 is a Sunday; local times in Asia/Shanghai
  def local(day, hour, min = 0) = ActiveSupport::TimeZone[ZONE].local(2026, 12, day, hour, min)

  def chain(**attributes)
    Backup.new(base_backup_id: 'b1', base_created_at: local(20, 2), latest_at: local(25, 2),
               pending_full: false, backup_storage: 'gitaly-1', **attributes)
  end

  def test_the_window_is_local_time_and_excludes_its_end_hour
    assert schedule.window_open?(local(28, 1))
    assert schedule.window_open?(local(28, 5, 59))
    refute schedule.window_open?(local(28, 6))
    refute schedule.window_open?(local(28, 0, 59))
    # 01:00 in Shanghai is 17:00 UTC of the day before
    assert schedule.window_open?(Time.utc(2026, 12, 27, 17))
  end

  def test_a_window_may_wrap_past_midnight_and_an_empty_one_never_opens
    wrapped = schedule(window_start_hour: 22, window_end_hour: 2)
    assert wrapped.window_open?(local(28, 23))
    assert wrapped.window_open?(local(28, 1))
    refute wrapped.window_open?(local(28, 12))
    refute schedule(window_start_hour: 3, window_end_hour: 3).window_open?(local(28, 3))
  end

  def test_an_unknown_time_zone_keeps_the_window_shut
    s = schedule(time_zone: 'Mars/Olympus')
    refute s.valid_time_zone?
    refute s.window_open?(local(28, 3))
  end

  def test_the_first_backup_and_a_pending_full_are_full_backups
    assert_equal :full, schedule.step_for(Backup.new(changed_at: local(26, 9)), storage: 'gitaly-1', at: local(28, 2))
    assert_equal :full, schedule.step_for(chain(pending_full: true), storage: 'gitaly-1', at: local(28, 2))
  end

  def test_sunday_takes_only_full_backups_of_changed_chains
    sunday = local(27, 2)
    assert_equal :full, schedule.step_for(chain(changed_at: local(26, 9)), storage: 'gitaly-1', at: sunday)
    # Changed before the chain started: nothing to do, and never an increment on Sunday
    assert_nil schedule.step_for(chain(changed_at: local(19, 9)), storage: 'gitaly-1', at: sunday)
    assert_nil schedule.step_for(chain(changed_at: nil), storage: 'gitaly-1', at: sunday)
  end

  def test_other_days_take_increments_of_changes_since_the_last_backup
    monday = local(28, 2)
    fresh = chain(base_created_at: local(27, 2), latest_at: local(27, 2))
    assert_equal :incremental, schedule.step_for(fresh.dup.tap { |b| b.changed_at = local(27, 15) },
                                                 storage: 'gitaly-1', at: monday)
    assert_nil schedule.step_for(fresh.dup.tap { |b| b.changed_at = local(26, 15) }, storage: 'gitaly-1', at: monday)
  end

  def test_a_chain_that_missed_its_full_backup_day_is_caught_up
    # The chain started on the 20th; Sunday the 27th's full backup never ran
    monday = local(28, 2)
    assert_equal :full, schedule.step_for(chain(changed_at: local(27, 15)), storage: 'gitaly-1', at: monday)
  end

  def test_a_repository_moved_to_another_storage_gets_a_full_backup
    moved = chain(base_created_at: local(27, 2), latest_at: local(27, 2), changed_at: local(26, 9))
    assert_equal :full, schedule.step_for(moved, storage: 'gitaly-2', at: local(28, 2))
  end

  def test_the_full_backup_day_is_configurable
    wednesday = schedule(full_backup_wday: 3)
    assert wednesday.full_backup_day?(local(30, 2))
    refute wednesday.full_backup_day?(local(27, 2))
  end
end
