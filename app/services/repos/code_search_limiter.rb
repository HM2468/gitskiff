# frozen_string_literal: true

module Repos
  # Bounds the content searches running at once: a search holds a Puma thread
  # and a core of the Gitaly node until git-grep ends, so at most MAX_RUNNING
  # run site-wide and one per user; the rest are refused, never queued. The
  # running searches are a cratos Redis sorted set scored by expiry, so the
  # slot of a request that died frees itself.
  module CodeSearchLimiter
    MAX_RUNNING = 5
    # Seconds; longer than a search can run (CodeSearchService::TIMEOUT)
    TTL = 10
    KEY = 'code-search:slots'

    # Returns 1 when this user already searches, 2 when the site is full
    TAKE_SCRIPT = <<~LUA
      redis.call('zremrangebyscore', KEYS[1], '-inf', ARGV[1])
      if redis.call('zscore', KEYS[1], ARGV[3]) then return 1 end
      if redis.call('zcard', KEYS[1]) >= tonumber(ARGV[2]) then return 2 end
      redis.call('zadd', KEYS[1], ARGV[4], ARGV[3])
      redis.call('expire', KEYS[1], ARGV[5])
      return 0
    LUA

    module_function

    # Yields while holding a slot and returns nil; returns :user_busy or
    # :site_busy without yielding when there is none
    def with_slot(user_id)
      now = Time.current.to_i
      taken = redis.eval(TAKE_SCRIPT, keys: [ KEY ], argv: [ now, MAX_RUNNING, user_id, now + TTL, TTL ])
      return taken == 1 ? :user_busy : :site_busy unless taken.zero?

      begin
        yield
      ensure
        redis.zrem(KEY, user_id.to_s)
      end
      nil
    end

    def redis = Gitskiff::Application.config.redis_cratos
  end
end
