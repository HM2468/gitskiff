# frozen_string_literal: true

require 'test_helper'

# RepoBackups::Slots against the real cratos Redis: the per-storage
# parallelism of the backup jobs — a slot per repository, released when its
# job ends, expired when the job died.
class RepoBackups::SlotsTest < ActiveSupport::TestCase
  include CratosRedisTestHelper

  setup do
    require_cratos_redis!
    # A storage name no real repository has, so the slots of this case are its own
    @storage = "itest-slots-#{SecureRandom.hex(4)}"
  end

  teardown { cratos_redis.del(RepoBackups::Slots.key(@storage)) }

  test 'a storage holds at most capacity repositories, one slot each' do
    assert RepoBackups::Slots.take(@storage, 1, 2)
    assert RepoBackups::Slots.take(@storage, 2, 2)
    assert RepoBackups::Slots.full?(@storage, 2)

    refute RepoBackups::Slots.take(@storage, 3, 2), 'the storage is full'
    refute RepoBackups::Slots.take(@storage, 1, 2), 'a repository holding a slot does not take a second one'
    assert RepoBackups::Slots.full?(@storage, 2)
  end

  test 'a released slot is free for the next repository' do
    assert RepoBackups::Slots.take(@storage, 1, 1)
    refute RepoBackups::Slots.take(@storage, 2, 1)

    RepoBackups::Slots.release(@storage, 1)
    refute RepoBackups::Slots.full?(@storage, 1)
    assert RepoBackups::Slots.take(@storage, 2, 1)
    # Releasing a slot that is already gone is harmless
    RepoBackups::Slots.release(@storage, 1)
    assert RepoBackups::Slots.full?(@storage, 1)
  end

  test 'the slot of a job that died expires with the lock TTL' do
    # A job that took its slot one TTL ago and never released it
    died = RepoBackups::Lock::TTL.seconds.ago
    assert RepoBackups::Slots.take(@storage, 1, 1, now: died)
    assert RepoBackups::Slots.full?(@storage, 1, now: died)

    refute RepoBackups::Slots.full?(@storage, 1), 'the slot expired since'
    assert RepoBackups::Slots.take(@storage, 2, 1), 'the next repository takes the expired slot'
  end

  test 'a slot is held for the whole TTL' do
    now = Time.current
    assert RepoBackups::Slots.take(@storage, 1, 1, now:)

    assert RepoBackups::Slots.full?(@storage, 1, now: now + RepoBackups::Lock::TTL - 60)
    refute RepoBackups::Slots.full?(@storage, 1, now: now + RepoBackups::Lock::TTL + 1)
  end
end
