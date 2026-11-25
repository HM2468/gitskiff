module RepoCounterCache
  extend ActiveSupport::Concern

  OPENED_ISSUES_KEY = 'opened_issues'

  def opened_issues_count_with_cache
    Rails.cache.fetch(count_cache_key(OPENED_ISSUES_KEY), expires_in: 1.days) do
      issues.phase_not_started.count(:id)
    end
  end

  def expire_count_cache(name)
    Rails.cache.delete(count_cache_key(name))
  end

  def count_cache_key(name)
    "repo.#{id}.count_cache.#{name}"
  end
end
