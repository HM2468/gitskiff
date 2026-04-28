module RepoCounterCache
  extend ActiveSupport::Concern

  OPENED_TICKETS_KEY = 'opened_tickets'

  def opened_tickets_count_with_cache
    Rails.cache.fetch(count_cache_key(OPENED_TICKETS_KEY), expires_in: 1.days) do
      self.tickets.opened.count(:id)
    end
  end

  def expire_count_cache(name)
    Rails.cache.delete(count_cache_key(name))
  end

  def count_cache_key(name)
    "repo.#{id}.count_cache.#{name}"
  end
end
