# frozen_string_literal: true

module Repos
  module Commits
    # One page of commit history for a ref, optionally filtered by path,
    # author and date range. `since` / `until` are dates or times; `until`
    # covers the whole day it names.
    #
    # Usage:
    #   result = Repos::Commits::ListService.new(repo, current_user,
    #              ref: 'main', path: 'app', author: 'alice', since: '2026-01-01',
    #              page: 1, per_page: 50).call
    #   result.payload # => { ref:, commits: Array<Commit>, total_count: }
    class ListService < Service::RepoBase
      include Pageable

      def call
        ref = params[:ref].presence || repo.default_branch
        return success(payload: { ref:, commits: [], total_count: 0 }) if repo.empty_repo?

        filters = {
          path:   params[:path].presence,
          author: params[:author].presence,
          after:  parse_time(params[:since]),
          before: parse_time(params[:until])&.end_of_day
        }.compact

        commits = repository.commits(ref, limit: per_page, offset: (page - 1) * per_page, **filters) || []
        total   = repository.raw_repository.count_commits(ref:, **filters)

        success(payload: { ref:, commits:, total_count: total })
      end

      private

      def parse_time(value)
        return nil if value.blank?

        Time.zone.parse(value.to_s)
      rescue ArgumentError
        nil
      end
    end
  end
end
