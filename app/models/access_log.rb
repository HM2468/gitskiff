# == Schema Information
#
# Table name: access_logs(Repository access statistics log)
#
#  id         :integer          not null, primary key
#  day        :integer          not null
#  ip         :string           not null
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
#  idx_access_log_repo_stat_created_user            (repo_id,stat_type,created_at,user_id)
#  idx_access_log_repo_stat_year_month_day_user_ip  (repo_id,stat_type,year,month,day,user_id,ip)
#  idx_access_log_team_created_stat                 (team_id,created_at,stat_type)
#

class AccessLog < ActiveRecord::Base
  attr_accessor :es_id
  belongs_to :repo
  belongs_to :user
  belongs_to :team

  validates :ip, length: { maximum: 255 }

  HTTP_ACCESS   = 0
  SSH_PULL      = 1
  HTTP_PULL     = 3
  SSH_PUSH      = 4
  HTTP_PUSH     = 6
  DOWNLOAD_ZIP  = 7

  STAT_TYPE = {
      0 => 'HTTP_ACCESS',
      1 => 'SSH_PULL',
      3 => 'HTTP_PULL',
      4 => 'SSH_PUSH',
      6 => 'HTTP_PUSH',
      7 => 'DOWNLOAD_ZIP'
  }

  after_commit :roll_update_document, on: :create

  class << self
    def preload_data(access_logs, associations, options = {})
      ActiveRecord::Associations::Preloader.new.preload(access_logs, associations)
      access_logs
    end

    def create_access_async(repo, user, stat_type, ip)
      user_id = user&.id || 0
      Git::ApiJob.perform_later('create_access_log', repo.id, '', user_id, stat_type, ip)
    end

    def create_access(repo, user, stat_type, ip)
      now = Time.now

      params = {
          team_id: repo.team_id,
          repo_id: repo.id,
          stat_type:,
          ip:,
          user_id: user.try(:id),
          year: now.year,
          month: now.month,
          day: now.day
      }

      if !user&.super_admin? || repo.member?(user)
        Rails.cache.fetch("access_log:#{params.values.join('-')}", expires_in: 1.day) do
          # id = AccessLog.where(params).select(:id).limit(1)[0]&.id
          access_init(params)
          true
        end
      end

      if repo.present? && repo.team_scoped?
        RepoStatistic.access_log_statistics_add(stat_type, repo.team_id, repo.id)
      end
    end

    # Override by Premium
    def access_init(params)
      log = AccessLog.new(params)
      log.roll_update_document
    end
  end
end
