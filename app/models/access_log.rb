# == Schema Information
#
# Table name: access_logs(Repository access statistics log)
#
#  id          :integer          not null, primary key
#  day         :integer          not null
#  month       :integer          not null
#  access_type :string           not null
#  year        :integer          not null
#  created_at  :datetime
#  updated_at  :datetime
#  repo_id     :integer          default(0)
#  team_id     :integer          default(0)
#  user_id     :integer          default(0)
#
# Indexes
#
#  idx_access_log_repo_type_created_user         (repo_id,access_type,created_at,user_id)
#  idx_access_log_repo_type_year_month_day_user  (repo_id,access_type,year,month,day,user_id) UNIQUE
#  idx_access_log_team_created_type              (team_id,created_at,access_type)
#

class AccessLog < ActiveRecord::Base
  belongs_to :repo
  belongs_to :user, optional: true
  belongs_to :team, optional: true

  # web_push covers browser-side repo writes (online edit / upload / merge /
  # conflict resolution) — gitaly reports these as protocol "web", distinct
  # from git-client ssh/http pushes.
  # web_view records repo page visits. The unique daily index makes it a
  # per-user-per-day visit metric (daily UV), not a raw page-view counter.
  enum :access_type, %w[web_view ssh_pull http_pull ssh_push http_push web_push download_zip].index_by(&:itself)

  PUSH_TYPES = %w[ssh_push http_push web_push].freeze
  PULL_TYPES = %w[ssh_pull http_pull download_zip].freeze

  class << self
    # Daily push counts per repo for the last `days` days (sparkline data).
    # Rows are unique per (user, type, day), so each point is daily pusher count.
    # Returns { repo_id => [count_day0, ..., count_dayN] }, oldest day first.
    def push_sparklines(repo_ids, days: 30)
      today = Date.current
      since = today - (days - 1)
      rows  = where(repo_id: repo_ids, access_type: PUSH_TYPES)
                .where(created_at: since.beginning_of_day..)
                .group(:repo_id, :year, :month, :day)
                .count
      days_range = (since..today).to_a
      repo_ids.index_with do |rid|
        days_range.map { |d| rows[[ rid, d.year, d.month, d.day ]].to_i }
      end
    end

    def create_access_async(repo, user, access_type)
      Git::ApiJob.perform_later('create_access_log', repo.id, '', user&.id || 0, access_type)
    end

    def create_access(repo, user, access_type)
      now = Time.current

      params = {
        team_id: repo.team_id,
        repo_id: repo.id,
        access_type: access_type.to_s,
        user_id: user&.id || 0,
        year: now.year,
        month: now.month,
        day: now.day
      }

      if !user&.super_admin? || repo.member?(user)
        # Cache is a cheap first-level dedup; the unique index makes
        # create_or_find_by the hard guarantee of one row per day.
        Rails.cache.fetch("access_log:#{params.values.join('-')}", expires_in: 1.day) do
          create_or_find_by(params)
          true
        end
      end

      if repo.team_scoped?
        RepoStatistic.access_log_statistics_add(params[:access_type], repo.team_id, repo.id)
      end
    end
  end
end
