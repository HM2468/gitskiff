# frozen_string_literal: true

# The repositories and teams of the header's quick navigation menu: the ones
# the user visited last, at most LIMIT of each. The header records a visit
# (navigation-visit controller → QuickNavigationMenuController#create).
#
# Redis keeps ids and visiting times alone, a sorted set per user and kind.
# Names, links, avatars and access are read from the database whenever the
# menu opens, so it follows every rename, transfer and membership change.
class RecentNavigation
  LIMIT = 5
  TTL = 90.days.to_i

  Entry = Data.define(:id, :label, :href, :avatar)

  def initialize(user)
    @user = user
  end

  # Records a visit of a repository and / or a team the user can read;
  # anything else is ignored.
  def record(repo_id:, team_id:)
    repo = Repo.find_by(id: repo_id) if repo_id.present?
    repo = nil if repo && !@user.can_read_repo?(repo)
    team = readable_teams.find_by(id: team_id) if team_id.present?
    return unless repo || team

    visited_at = Time.current.to_f
    Sidekiq.redis do |redis|
      { repos: repo, teams: team }.each do |kind, record|
        next unless record

        redis.multi do |transaction|
          transaction.call('ZADD', key(kind), 'GT', visited_at, record.id)
          transaction.call('ZREMRANGEBYRANK', key(kind), 0, -LIMIT - 1)
          transaction.call('EXPIRE', key(kind), TTL)
        end
      end
    end
  end

  # [repositories, teams] the user can read, the most recently visited first
  def entries
    [ repo_entries, team_entries ]
  end

  private

  def repo_entries
    ids = visited_ids(:repos)
    repos = Repo.where(id: ids).includes(:namespace).index_by(&:id)
    forget(:repos, ids - repos.keys)

    repos.values_at(*ids).compact.filter_map { |repo| repo_entry(repo) if @user.can_read_repo?(repo) }
  end

  def team_entries
    ids = visited_ids(:teams)
    teams = Team.where(id: ids).index_by(&:id)
    forget(:teams, ids - teams.keys)
    readable = readable_teams.where(id: ids).ids

    teams.values_at(*ids).compact.filter_map { |team| team_entry(team) if readable.include?(team.id) }
  end

  def repo_entry(repo)
    namespace = repo.namespace
    return unless namespace

    Entry.new(
      id: repo.id,
      label: repo.path_with_namespace,
      href: Gitskiff::Routes.url_helpers.repo_path(namespace.complete_path.presence || namespace.path, repo.path),
      avatar: nil
    )
  end

  def team_entry(team)
    Entry.new(
      id: team.id,
      label: team.name.presence || team.path,
      href: Gitskiff::Routes.url_helpers.team_home_path(team.complete_path.presence || team.path),
      avatar: team
    )
  end

  def visited_ids(kind)
    Sidekiq.redis { |redis| redis.call('ZREVRANGE', key(kind), 0, LIMIT - 1) }.map(&:to_i)
  end

  # Ids of deleted records give their places back
  def forget(kind, ids)
    Sidekiq.redis { |redis| redis.call('ZREM', key(kind), *ids) } if ids.any?
  end

  def readable_teams
    return Team.all if @user.team_admin?

    Team.where(id: @user.team_members.where(active: true).select(:team_id))
  end

  def key(kind)
    "recent_navigation:#{@user.id}:#{kind}"
  end
end
