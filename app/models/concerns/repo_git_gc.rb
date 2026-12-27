# The gate around a garbage collection of the repository. The danger zone
# starts one (Repos::GitGc::StartService → Repository::GarbageCollectJob),
# and while the lock is held pushes (GitApi::AccessService), merges and web
# file edits are refused through git_gc_locked?. The lock lives in the
# cratos Redis as "git_gc_<id>", expires with the Gitaly call timeout (a
# job that dies never keeps the gate closed for good) and carries the token
# of the run that took it, so that only that run releases it; the danger
# zone drops it by hand once it has been held for five minutes.
module RepoGitGc
  extend ActiveSupport::Concern

  # Releases the lock only while it still carries the run's token: the
  # value is "started_iso,token", the token is what follows the comma
  UNLOCK_SCRIPT = <<~LUA
    local value = redis.call('get', KEYS[1])
    if value then
      local sep = string.find(value, ',', 1, true)
      if sep and string.sub(value, sep + 1) == ARGV[1] then
        return redis.call('del', KEYS[1])
      end
    end
    return 0
  LUA

  def redis_cratos
    Gitskiff::Application.config.redis_cratos
  end

  def git_gc_key
    "git_gc_#{id}"
  end

  # Takes the lock for a run (SET NX): returns the run's token, or nil
  # when a collection already runs
  def git_gc_lock
    token = SecureRandom.hex(16)
    value = "#{Time.current.iso8601},#{token}"
    token if redis_cratos.set(git_gc_key, value, ex: Gitaly::Client.max_timeout, nx: true)
  end

  # When the running collection started; nil when none runs
  def git_gc_created_at
    value = redis_cratos.get(git_gc_key)
    Time.zone.parse(value.split(',').first) if value
  end

  def git_gc_locked?
    !!redis_cratos.get(git_gc_key)
  end

  # Releases the lock: a run passes its token and only lets go of its own
  # lock; the danger zone's cancel passes none and drops whoever's
  def git_gc_unlock(token = nil)
    if token
      redis_cratos.eval(UNLOCK_SCRIPT, keys: [ git_gc_key ], argv: [ token ])
    else
      redis_cratos.del(git_gc_key)
    end
  end

  # A collection that has run for five minutes may be released by hand:
  # the Gitaly call is over by then for all but huge repositories, and a
  # run whose job died would otherwise keep the gate closed for the lock's
  # whole TTL. False when nothing runs (TTL -2) or the lock has no TTL (-1)
  def allowed_cancel_git_gc
    ttl = redis_cratos.ttl(git_gc_key).to_i
    ttl >= 0 && ttl < Gitaly::Client.max_timeout - 5.minutes.to_i
  end

  def async_git_gc(prune_expire, token)
    Repository::GarbageCollectJob.perform_later(id, prune_expire, token)
  end
end
