# == Schema Information
#
# Table name: access_logs(Repository access statistics log)
#
#  id         :integer          not null, primary key
#  day        :integer          not null
#  month      :integer          not null
#  stat_type  :integer          default(0)
#  year       :integer          not null
#  created_at :datetime
#  updated_at :datetime
#  repo_id    :integer          default(0)
#  team_id    :integer          default(0)
#  user_id    :integer          default(0)
#
# Indexes
#
#  idx_access_log_repo_stat_created_user           (repo_id,stat_type,created_at,user_id)
#  idx_access_log_repo_stat_year_month_day_user    (repo_id,stat_type,year,month,day,user_id) UNIQUE
#  idx_access_log_team_created_stat                (team_id,created_at,stat_type)
#

class AccessLog < ActiveRecord::Base
  belongs_to :repo
  belongs_to :user, optional: true
  belongs_to :team, optional: true

  # Value 2 was never assigned historically; kept skipped to preserve stored data.
  enum :stat_type, {
    http_access:  0,
    ssh_pull:     1,
    http_pull:    3,
    ssh_push:     4,
    http_push:    5,
    download_zip: 6
  }

  PUSH_TYPES = %w[ssh_push http_push].freeze
  PULL_TYPES = %w[ssh_pull http_pull download_zip].freeze

  class << self
    def create_access_async(repo, user, stat_type)
      Git::ApiJob.perform_later('create_access_log', repo.id, '', user&.id || 0, stat_type)
    end

    def create_access(repo, user, stat_type)
      now = Time.current

      params = {
        team_id: repo.team_id,
        repo_id: repo.id,
        stat_type: stat_type.to_s,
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
        RepoStatistic.access_log_statistics_add(params[:stat_type], repo.team_id, repo.id)
      end
    end
  end
end
