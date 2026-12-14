# frozen_string_literal: true

class RecentNavigation
  LIMIT = 50
  TTL = 90.days.to_i

  def initialize(user)
    @user = user
  end

  def record(repo_id:, team_id:)
    repo = Repo.find_by(id: repo_id) if repo_id.present?
    repo = nil if repo && !@user.can_read_repo?(repo)
    team = readable_teams.find_by(id: team_id) if team_id.present?
    return unless repo || team

    Sidekiq.redis do |redis|
      redis.multi do |transaction|
        { repos: repo, teams: team }.each do |kind, record|
          next unless record

          transaction.call('ZADD', key(kind), 'GT', Time.current.to_f, record.id)
          transaction.call('ZREMRANGEBYRANK', key(kind), 0, -LIMIT - 1)
          transaction.call('EXPIRE', key(kind), TTL)
        end
      end
    end
  end

  def entries
    repo_ids, team_ids = Sidekiq.redis do |redis|
      %i[repos teams].map { |kind| redis.call('ZREVRANGE', key(kind), 0, LIMIT - 1).map(&:to_i) }
    end
    repos = Repo.includes(namespace: %i[team user]).where(id: repo_ids).index_by(&:id)
    levels = @user.repo_access_levels(repos.values)
    readable_repos = repo_ids.filter_map do |id|
      repo = repos[id]
      repo if repo&.namespace && (repo.visibility_public? || levels.fetch(id) >= RepoMember::READER)
    end
    teams = readable_teams.where(id: team_ids).index_by(&:id)
    [readable_repos, team_ids.filter_map { |id| teams[id] }]
  end

  private

  def readable_teams
    return Team.all if @user.team_admin?

    Team.where(id: @user.team_members.where(active: true).select(:team_id))
  end

  def key(kind)
    "recent_navigation:#{@user.id}:#{kind}"
  end
end
