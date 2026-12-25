# frozen_string_literal: true

require 'test_helper'

# RepoBackups::Lock against the real cratos Redis: one holder per repository,
# only the holder renews or releases, and the block's end always frees it.
class RepoBackups::LockTest < ActiveSupport::TestCase
  include CratosRedisTestHelper

  # A repository id no test creates
  REPO_ID = 2**62 - 1

  setup do
    require_cratos_redis!
    cratos_redis.del(RepoBackups::Lock.key(REPO_ID))
  end

  teardown { cratos_redis.del(RepoBackups::Lock.key(REPO_ID)) }

  def key = RepoBackups::Lock.key(REPO_ID)

  test 'a second caller is refused while the lock is held, and takes it once it is free' do
    held = RepoBackups::Lock.with(REPO_ID) do |lock|
      assert lock.renew!
      refute RepoBackups::Lock.with(REPO_ID) { flunk 'a second holder got the lock' }
      true
    end

    assert held
    assert_nil cratos_redis.get(key)
    assert RepoBackups::Lock.with(REPO_ID) { true }, 'the lock is free again after the block'
  end

  test 'an exception in the block still releases the lock' do
    assert_raises(ArgumentError) { RepoBackups::Lock.with(REPO_ID) { raise ArgumentError, 'backup blew up' } }

    assert_nil cratos_redis.get(key)
  end

  test 'only the holder renews or releases' do
    holder = RepoBackups::Lock.new(REPO_ID)
    assert holder.acquire
    token = cratos_redis.get(key)
    intruder = RepoBackups::Lock.new(REPO_ID)

    refute intruder.acquire
    refute intruder.renew!
    assert_equal 0, intruder.release
    assert_equal token, cratos_redis.get(key), 'the intruder must not have released the holder’s lock'

    assert holder.renew!
    assert_equal 1, holder.release
    assert_nil cratos_redis.get(key)
    assert_equal 0, holder.release, 'releasing twice is harmless'
  end

  test 'the lock expires by itself and a renewal starts the TTL over' do
    holder = RepoBackups::Lock.new(REPO_ID)
    assert holder.acquire
    ttl = cratos_redis.ttl(key)
    assert_operator ttl, :>, 0
    assert_operator ttl, :<=, RepoBackups::Lock::TTL

    cratos_redis.expire(key, 60)
    assert holder.renew!
    assert_includes (RepoBackups::Lock::TTL - 2)..RepoBackups::Lock::TTL, cratos_redis.ttl(key)
  end

  test 'an expired lock can be taken again and its old holder is left without one' do
    old = RepoBackups::Lock.new(REPO_ID)
    assert old.acquire
    # What Redis does when the TTL runs out
    cratos_redis.del(key)

    # (assert would take the block itself: bind it to Lock.with first)
    taken = RepoBackups::Lock.with(REPO_ID) do |lock|
      refute old.renew!
      assert_equal 0, old.release
      assert lock.renew!
      true
    end
    assert taken
  end
end
