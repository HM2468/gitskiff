# frozen_string_literal: true

module RepoBackups
  # The per-repository lock every backup, prune, restore and backup deletion
  # runs under (the cratos Redis key "repo-backup:<repo_id>"). Gitaly cannot
  # serialize BackupRepository against PruneRepositoryBackups: an increment
  # that read LATEST before a full backup and committed after the prune would
  # point LATEST back at a deleted chain. The lock carries the holder's token,
  # so only the holder renews or releases it, and expires after one Gitaly
  # call's maximum timeout, so a job that died never keeps it for good; the
  # holder renews it before each Gitaly call.
  class Lock
    TTL = Gitaly::Client.max_timeout + 10.minutes.to_i

    # Renews or releases the lock only while it still carries the token
    RENEW_SCRIPT = <<~LUA
      if redis.call('get', KEYS[1]) == ARGV[1] then
        return redis.call('expire', KEYS[1], ARGV[2])
      end
      return 0
    LUA
    RELEASE_SCRIPT = <<~LUA
      if redis.call('get', KEYS[1]) == ARGV[1] then
        return redis.call('del', KEYS[1])
      end
      return 0
    LUA

    # Yields the held lock; returns false without yielding when another run
    # holds it
    def self.with(repo_id)
      lock = new(repo_id)
      return false unless lock.acquire

      begin
        yield lock
      ensure
        lock.release
      end
      true
    end

    def self.key(repo_id) = "repo-backup:#{repo_id}"

    def self.held?(repo_id) = Gitskiff::Application.config.redis_cratos.exists?(key(repo_id))

    attr_reader :token

    # A token takes over a lock acquired elsewhere: a manual run acquires it
    # in the request and hands it to its job, which renews and releases it
    def initialize(repo_id, token: SecureRandom.hex(16))
      @key = self.class.key(repo_id)
      @token = token
    end

    def acquire = !!redis.set(@key, @token, ex: TTL, nx: true)

    def renew! = redis.eval(RENEW_SCRIPT, keys: [ @key ], argv: [ @token, TTL ]) == 1

    def release = redis.eval(RELEASE_SCRIPT, keys: [ @key ], argv: [ @token ])

    private

    def redis = Gitskiff::Application.config.redis_cratos
  end
end
