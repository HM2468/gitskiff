# frozen_string_literal: true

module Repos
  # Namespace-level summary for the repo list mid bar: repo counts, primary
  # language distribution and the most active repos of the last 30 days.
  class OverviewService
    include PageSizes

    ACTIVE_DAYS = 30

    attr_reader :repos

    # repos - unfiltered, unpaginated Repo relation of the namespace
    def initialize(repos)
      @repos = repos.unscope(:order, :limit, :offset)
    end

    def call
      {
        counts:,
        languages:,
        active_repos:
      }
    end

    # { total:, public:, private:, archived: } alone — for a list whose header
    # filters by them without the rest of the overview
    def counts
      by_visibility = repos.group('repos.visibility').count
      {
        total:    by_visibility.values.sum,
        public:   by_visibility['public'].to_i,
        private:  by_visibility['private'].to_i,
        archived: repos.archived.count
      }
    end

    private

    # Repos grouped by primary language (first non-"Other" lang_stats entry),
    # most common first: [{ language:, color:, count: }]
    def languages
      primaries = repos.pluck(:lang_stats).filter_map do |stats|
        Array(stats).find { |s| s[:language].present? && s[:language] != 'Other' }
      end

      primaries.group_by { |s| s[:language] }
               .map { |lang, list| { language: lang, color: list.first[:color].presence || '#9ca3af', count: list.size } }
               .sort_by { |l| [ -l[:count], l[:language] ] }
    end

    # [{ repo:, count: }] ordered by push count over the last ACTIVE_DAYS days.
    def active_repos
      counts = AccessLog.where(repo_id: repos.select(:id), access_type: AccessLog::PUSH_TYPES)
                        .where(created_at: ACTIVE_DAYS.days.ago.beginning_of_day..)
                        .group(:repo_id)
                        .order(Arel.sql('COUNT(*) DESC'))
                        .limit(PAGE_SIZE_SM)
                        .count
      by_id = Repo.where(id: counts.keys).includes(:namespace).index_by(&:id)
      counts.filter_map { |id, count| { repo: by_id[id], count: } if by_id[id] }
    end
  end
end
