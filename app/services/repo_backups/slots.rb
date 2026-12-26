# frozen_string_literal: true

module RepoBackups
  # The backup jobs queued or running per storage (a cratos Redis sorted set
  # "repo-backup:slots:<storage>" of repo ids, scored by expiry), so
  # Git::BackupRepositoriesJob keeps at most concurrency_per_storage of them
  # per Gitaly node. A job frees its slot when it ends; a slot whose job died
  # expires with the lock's TTL.
  module Slots
    # Takes a slot for repo_id unless it holds one or the storage is full
    TAKE_SCRIPT = <<~LUA
      redis.call('zremrangebyscore', KEYS[1], '-inf', ARGV[1])
      if redis.call('zscore', KEYS[1], ARGV[3]) then return 0 end
      if redis.call('zcard', KEYS[1]) >= tonumber(ARGV[2]) then return 0 end
      redis.call('zadd', KEYS[1], ARGV[4], ARGV[3])
      return 1
    LUA

    module_function

    def take(storage, repo_id, capacity, now: Time.current)
      redis.eval(TAKE_SCRIPT, keys: [ key(storage) ],
                              argv: [ now.to_i, capacity, repo_id, now.to_i + Lock::TTL ]) == 1
    end

    def release(storage, repo_id) = redis.zrem(key(storage), repo_id.to_s)

    # Whether a scheduled job of repo_id is queued or running
    def held?(storage, repo_id, now: Time.current)
      expires_at = redis.zscore(key(storage), repo_id.to_s)
      !expires_at.nil? && expires_at > now.to_i
    end

    def full?(storage, capacity, now: Time.current)
      redis.zremrangebyscore(key(storage), '-inf', now.to_i)
      redis.zcard(key(storage)) >= capacity
    end

    def key(storage) = "repo-backup:slots:#{storage}"

    def redis = Gitskiff::Application.config.redis_cratos
  end
end
