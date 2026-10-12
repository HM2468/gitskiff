# frozen_string_literal: true

module Gitskiff
  class RepoRouteConstraint
    # Per-process LRU caches with TTL; size is a byte budget, not an entry count
    PROCESS_CACHE  = ActiveSupport::Cache::MemoryStore.new(size: 2.megabytes, expires_in: 5.minutes)
    NEGATIVE_CACHE = ActiveSupport::Cache::MemoryStore.new(size: 4.megabytes, expires_in: 1.minute)

    def matches?(request)
      ns_id = request.env['gitskiff.namespace_id']
      return false unless ns_id

      repo_path = request.path.split('/')[2].to_s.delete_suffix('.git')
      return false if repo_path.blank?
      return false unless Gitskiff::Regex.repo_path_regex.match?(repo_path)

      key = "#{ns_id}:#{repo_path.downcase}"
      return false if NEGATIVE_CACHE.read(key)

      if (repo_id = PROCESS_CACHE.read(key))
        request.env['gitskiff.repo_id'] = repo_id
        return true
      end

      repo = Repo.where(namespace_id: ns_id)
                 .where('lower(path) = ?', repo_path.downcase)
                 .select(:id).first
      if repo
        PROCESS_CACHE.write(key, repo.id)
        request.env['gitskiff.repo_id'] = repo.id
        true
      else
        NEGATIVE_CACHE.write(key, true)
        false
      end
    end
  end
end
