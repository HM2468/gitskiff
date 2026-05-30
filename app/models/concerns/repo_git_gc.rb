module RepoGitGc
  extend ActiveSupport::Concern

  def redis_cratos
    Gitskiff::Application.config.redis_cratos
  end

  def git_gc_key
    "git_gc_#{id}"
  end

  def git_gc_lock
    size = repo_info.repo_size.to_i
    created_at = Time.now
    finish_at = created_at + [ size * 0.25, 30 ].max
    redis_cratos.set(git_gc_key, "#{created_at.iso8601},#{finish_at.iso8601}", ex: Gitskiff::GitalyClient.max_timeout, nx: true)
  end

  def git_gc_created_at
    return unless value = redis_cratos.get(git_gc_key)
    Time.parse(value.split('.').first)
  rescue ArgumentError
    ttl = redis_cratos.ttl(git_gc_key).to_i
    Time.now - Gitskiff::GitalyClient.max_timeout - ttl
  end

  def git_gc_finish_at
    return unless value = redis_cratos.get(git_gc_key)
    Time.parse(value.split(',').last)
  rescue ArgumentError
    ttl = redis_cratos.ttl(git_gc_key).to_i
    Time.now - Gitskiff::GitalyClient.max_timeout - ttl
  end

  def git_gc_unlock
    redis_cratos.del(git_gc_key)
  end

  def git_gc_locked?
    !!redis_cratos.get(git_gc_key)
  end

  def allowed_cancel_git_gc
    had_past_5_min = Gitskiff::GitalyClient.max_timeout - 5.minutes.to_i
    redis_cratos.ttl(git_gc_key).to_i < had_past_5_min
  end

  def async_git_gc(prune_expire)
    return if git_gc_locked?

    GitGcUserTicket::TriggerJob.perform_later(id, prune_expire)

    on_repo_after_git_gc
  end

  def on_repo_after_git_gc
  end
end
