# frozen_string_literal: true

module Repos
  # Data for the repo Insights page: KPIs, daily access trend per access type
  # (access_logs), language distribution and per-member contributions.
  class InsightsService < Service::RepoBase
    ACCESS_DAYS       = 30
    CONTRIBUTION_DAYS = 90
    # Cap on contributor bars so the chart stays readable.
    MAX_CONTRIBUTORS  = 20

    def call
      {
        kpis:,
        access_trend:,
        languages:,
        contributions:
      }
    end

    private

    def kpis
      {
        branches:   repository.branches.length,
        tags:       repository.tags.length,
        releases:   repo.releases_count,
        open_prs:   repo.pull_requests.where(state_int: [ PullRequest::STATE_INT[:opened], PullRequest::STATE_INT[:reopened] ]).count,
        open_issues: repo.issues.active.not_finished.count,
        visitors:   access_scope(ACCESS_DAYS).where(access_type: 'web_view').distinct.count(:user_id)
      }
    end

    # Rows are unique per (user, type, day), so each point is the number of
    # distinct users performing that access type on that day.
    # { labels: ['09-01', ...], series: { 'web_view' => [..], ... } }
    def access_trend
      days = window(ACCESS_DAYS)
      rows = access_scope(ACCESS_DAYS).group(:access_type, :year, :month, :day).count
      series = AccessLog.access_types.keys.index_with do |type|
        days.map { |d| rows[[ type, d.year, d.month, d.day ]].to_i }
      end
      { labels: days.map { |d| d.strftime('%m-%d') }, series: series.select { |_, data| data.any?(&:positive?) } }
    end

    def languages
      langs = repo.lang_stats.is_a?(Array) ? repo.lang_stats : []
      langs.map { |lang| { language: lang[:language], color: lang[:color], percent: lang[:percent].to_f.round(1) } }
    end

    # Per-member activity in the last CONTRIBUTION_DAYS days:
    # push days, PRs opened, PRs merged (authored), issues created.
    def contributions
      since = CONTRIBUTION_DAYS.days.ago.beginning_of_day
      members = repo.can_assignee_users.uniq
      ids = members.map(&:id)

      push_days = access_scope(CONTRIBUTION_DAYS).where(access_type: AccessLog::PUSH_TYPES, user_id: ids)
                                               .group(:user_id).distinct.count(Arel.sql('(year, month, day)'))
      prs = repo.pull_requests.where(author_id: ids, created_at: since..)
      prs_opened = prs.group(:author_id).count
      prs_merged = prs.where(state_int: PullRequest::STATE_INT[:merged]).group(:author_id).count
      issues = repo.issues.active.where(author_id: ids, created_at: since..).group(:author_id).count

      rows = members.map do |user|
        { name: user.name.presence || user.username, pushes: push_days[user.id].to_i, prs_opened: prs_opened[user.id].to_i,
          prs_merged: prs_merged[user.id].to_i, issues: issues[user.id].to_i }
      end
      rows.each { |row| row[:total] = row.values_at(:pushes, :prs_opened, :prs_merged, :issues).sum }
      rows.select { |row| row[:total].positive? }.sort_by { |row| -row[:total] }.first(MAX_CONTRIBUTORS)
    end

    def access_scope(days)
      AccessLog.where(repo_id: repo.id, created_at: window(days).first.beginning_of_day..)
    end

    def window(days)
      today = Date.current
      ((today - (days - 1))..today).to_a
    end
  end
end
