# frozen_string_literal: true

module Gitskiff
  class RepoRouteConstraint
    PROCESS_CACHE  = LruRedux::TTL::Cache.new(5000, 5 * 60)
    NEGATIVE_CACHE = LruRedux::TTL::Cache.new(10000, 60)

    def matches?(request)
      ns_id = request.env['gitskiff.namespace_id']
      return false unless ns_id

      repo_path = request.path.split('/')[2].to_s.delete_suffix('.git')
      return false if repo_path.blank?
      return false unless Gitskiff::Regex.repo_path_regex.match?(repo_path)

      key = "#{ns_id}:#{repo_path.downcase}"
      return false if NEGATIVE_CACHE[key]

      if (repo_id = PROCESS_CACHE[key])
        request.env['gitskiff.repo_id'] = repo_id
        return true
      end

      repo = Repo.where(namespace_id: ns_id)
                 .where('lower(path) = ?', repo_path.downcase)
                 .select(:id).first
      if repo
        PROCESS_CACHE[key] = repo.id
        request.env['gitskiff.repo_id'] = repo.id
        true
      else
        NEGATIVE_CACHE[key] = true
        false
      end
    end
  end
end
