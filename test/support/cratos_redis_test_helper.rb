# frozen_string_literal: true

# The cratos Redis of the test process — the host's Redis, the one the dev
# stack uses too — for the suites that exercise the Redis-backed pieces
# (RepoBackups::Lock / Slots, the backup jobs). A case that needs it calls
# require_cratos_redis! in its setup and is skipped when it is not running;
# the keys it writes are namespaced so they cannot meet the dev stack's.
module CratosRedisTestHelper
  def cratos_redis = Gitskiff::Application.config.redis_cratos

  def require_cratos_redis!
    cratos_redis.ping == 'PONG' || skip('Redis (cratos) is not running')
  rescue Redis::BaseError
    skip 'Redis (cratos) is not running'
  end
end
