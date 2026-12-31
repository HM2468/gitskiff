# frozen_string_literal: true

# The data of the header's quick navigation menu: the repositories and teams
# the user visited last, at most LIMIT of each, kept in Redis alone. The header
# records a visit (navigation-visit controller → QuickNavigationMenuController
# #create): the record is loaded, checked for access and written together
# with what the menu shows for it — label, link and avatar — as a member of
# a sorted set by visiting time and as a field of a hash next to it. The
# menu reads those two keys and nothing else, so an entry stays as recorded
# until the user visits LIMIT others or it expires: access lost later, a
# rename or a deletion is not reflected, and the page the link leads to
# still decides on its own.
class RecentNavigation
  LIMIT = 5
  TTL = 90.days.to_i

  Avatar = Data.define(:name, :avatar_url)
  Entry  = Data.define(:id, :label, :href, :avatar)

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
      { repos: repo && entry_for(repo), teams: team && entry_for(team) }.each do |kind, entry|
        next unless entry

        redis.multi do |transaction|
          transaction.call('ZADD', key(kind), 'GT', visited_at, entry.id)
          transaction.call('ZREMRANGEBYRANK', key(kind), 0, -LIMIT - 1)
          transaction.call('EXPIRE', key(kind), TTL)
          transaction.call('HSET', data_key(kind), entry.id, payload_for(entry))
          transaction.call('EXPIRE', data_key(kind), TTL)
        end
        forget_dropped(redis, kind)
      end
    end
  end

  # [repositories, teams], the most recently visited first. An id without
  # its data (recorded before the data was kept) is passed over.
  def entries
    Sidekiq.redis do |redis|
      %i[repos teams].map do |kind|
        ids = redis.call('ZREVRANGE', key(kind), 0, LIMIT - 1)
        payloads = ids.empty? ? [] : redis.call('HMGET', data_key(kind), *ids)
        ids.zip(payloads).filter_map { |id, payload| payload && load_entry(id, payload) }
      end
    end
  end

  private

  def entry_for(record)
    case record
    when Repo
      namespace = record.namespace
      return unless namespace

      Entry.new(
        id: record.id,
        label: record.path_with_namespace,
        href: Gitskiff::Routes.url_helpers.repo_path(namespace.complete_path.presence || namespace.path, record.path),
        avatar: avatar_for(namespace.team? ? namespace.team : namespace.user)
      )
    when Team
      Entry.new(
        id: record.id,
        label: record.name.presence || record.path,
        href: Gitskiff::Routes.url_helpers.team_home_path(record.complete_path.presence || record.path),
        avatar: avatar_for(record)
      )
    end
  end

  # What shared/_avatar reads from a User or Team: the name it falls back
  # through and the uploaded picture, if there is one
  def avatar_for(subject)
    return unless subject

    Avatar.new(
      name: subject.name.presence || subject.try(:username).presence || subject.try(:path).to_s,
      avatar_url: subject.avatar_url
    )
  end

  def payload_for(entry)
    JSON.generate(label: entry.label, href: entry.href, avatar: entry.avatar.to_h)
  end

  def load_entry(id, payload)
    data = JSON.parse(payload, symbolize_names: true)
    Entry.new(id: id.to_i, label: data[:label], href: data[:href], avatar: Avatar.new(**data[:avatar]))
  end

  # The hash keeps a field per id of the sorted set; the ids the trim in
  # #record dropped lose theirs
  def forget_dropped(redis, kind)
    dropped = redis.call('HKEYS', data_key(kind)) - redis.call('ZRANGE', key(kind), 0, -1)
    redis.call('HDEL', data_key(kind), *dropped) if dropped.any?
  end

  def readable_teams
    return Team.all if @user.team_admin?

    Team.where(id: @user.team_members.where(active: true).select(:team_id))
  end

  def key(kind)
    "recent_navigation:#{@user.id}:#{kind}"
  end

  def data_key(kind)
    "#{key(kind)}:data"
  end
end
