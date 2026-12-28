# frozen_string_literal: true

require 'test_helper'

# The repository's branch-sync lock (Branch.with_sync_lock): one sync at a
# time, released by its holder — and by nobody else: a sync that ran past the
# lock's TTL must not release the lock its successor took. The syncs
# themselves (Repos::Branches::SyncJob, Repos::Branches::SyncService) are covered by
# the git lane.
class BranchTest < ActiveSupport::TestCase
  REPO_ID = 42

  def key = Branch.send(:sync_lock_key, REPO_ID)

  teardown { Rails.cache.delete(key) }

  test 'the lock is taken once and released by the sync that took it' do
    assert_not Branch.sync_locked?(REPO_ID)

    assert_equal :done, Branch.with_sync_lock(REPO_ID) { Branch.sync_locked?(REPO_ID) ? :done : :skipped }
    assert_not Branch.sync_locked?(REPO_ID), 'the holder releases it'

    assert_equal :first, Branch.with_sync_lock(REPO_ID) { Branch.with_sync_lock(REPO_ID) { :second } || :first },
                 'a second sync while the lock is held runs nothing'
  end

  test 'a sync that raised still releases the lock' do
    assert_raises(IOError) { Branch.with_sync_lock(REPO_ID) { raise IOError, 'sync failed' } }

    assert_not Branch.sync_locked?(REPO_ID)
  end

  test "a sync whose lock was taken over does not release the successor's lock" do
    Branch.with_sync_lock(REPO_ID) do
      # The lock expired under this sync and another one took it meanwhile
      Rails.cache.write(key, 'successor', expires_in: Branch::SYNC_LOCK_TTL)
    end

    assert_equal 'successor', Rails.cache.read(key), 'the former holder leaves the successor alone'
    assert Branch.sync_locked?(REPO_ID)
  end
end
