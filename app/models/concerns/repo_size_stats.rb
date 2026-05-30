module RepoSizeStats
  extend ActiveSupport::Concern

  def count_repo_size_key
    "count_repo_size_key_#{id}"
  end

  def commit_size_key
    "count_commit_size_key_#{id}"
  end

  def files_count_key
    "count_files_key_#{id}"
  end

  def repo_lang_stats_key
    "repo_lang_stats_key_#{id}"
  end

  def refresh_repo_size_key
    "repo_#{id}_refresh_repo_size_key"
  end

  def repo_size
    size = repo_info.repo_size rescue 0.1

    Rails.cache.fetch(count_repo_size_key, expires_in: 7.days) do
      Repo::StatsJob.perform_later('count_repo_size', id)
    end

    size
  end

  def repo_size_without_recount
    repo_info.repo_size rescue 0
  end

  def commits_count
    repo_info.commits_count rescue 0
  end

  def files_count
    repo_info.files_count rescue 0
  end

  def update_commits_count
    Rails.cache.fetch(commit_size_key, expires_in: 7.days) do
      Repo::StatsJob.perform_later('commits_count', id)
    end
  end

  def update_files_count
    Rails.cache.fetch(files_count_key, expires_in: 7.days) do
      Repo::StatsJob.perform_later('files_count', id)
    end
  end

  def update_contributors_count
    set_contributors_count
  end

  def set_contributors_count
    count = repository.contributors.count
    repo_info.update_column(:contributors_count, count)
  end

  def update_lang_stats
    return if lang_stats.blank? && fork?

    Rails.cache.fetch(repo_lang_stats_key, expires_in: 1.day) do
      Repo::StatsJob.perform_later('lang_stats', id)
    end
  end

  def async_update_size
    raw_repo_size_refresh
  end

  def raw_repo_size_refresh
    Rails.cache.delete(count_repo_size_key)
    Rails.cache.delete(namespace.repo_size_key) if in_team? && namespace.respond_to?(:repo_size_key)
    repo_size
  end

  def pack_time
    case repo_size
    when 0...10
      '<3s'
    when 10...100
      '<10s'
    when 100...500
      '<15s'
    when 500...1024
      '<30s'
    else
      '>60s'
    end
  end

  def get_repo_refresh_status
    status = Rails.cache.read(refresh_repo_size_key)
    status.is_a?(Hash) ? status : { rest_count: Repo::REPO_REFRESH_COOL_DOWN_COUNT, status: Repo::PENDING }
  end

  def repo_size_refreshing?
    Rails.cache.exist?(refresh_repo_size_key) && get_repo_refresh_status[:status] == Repo::REFRESHING
  end

  def repo_size_refreshed?
    Rails.cache.exist?(refresh_repo_size_key) && get_repo_refresh_status[:status] == Repo::REFRESHED
  end

  def rest_refresh_count
    get_repo_refresh_status[:rest_count]
  end

  def repo_size_refreshed
    refresh_status = get_repo_refresh_status
    refresh_status[:status] = Repo::REFRESHED
    Rails.cache.write(refresh_repo_size_key, refresh_status, expires_in: repo_size_refresh_expires_in)
    namespace.used_space_refreshed(repo_id) if in_team? && namespace.respond_to?(:used_space_refreshed)
  end

  def repo_size_refresh
    refresh_status = get_repo_refresh_status
    rest_count = refresh_status[:rest_count]
    status = refresh_status[:status]

    if status != Repo::REFRESHING && rest_count > 0
      refresh_status = { rest_count: rest_count - 1, status: Repo::REFRESHING }
      expires_in = (Repo::PENDING == status) ? Repo::REPO_REFRESH_COOL_DOWN_TIME : repo_size_refresh_expires_in
      Rails.cache.write(refresh_repo_size_key, refresh_status, expires_in:)
      raw_repo_size_refresh
    end

    refresh_status
  end

  def repo_size_refresh_cool_down_time
    expires_at = Rails.cache.send(:read_entry, refresh_repo_size_key, {}).try(:expires_at)
    return { hours: 0, minutes: 0 } unless expires_at

    time_seconds = Time.at(expires_at) - Time.now
    mm, _ss = time_seconds.divmod(60)
    hh, mm = mm.divmod(60)
    { hours: hh, minutes: mm }
  end

  def repo_size_refresh_expires_in
    expires_at = Rails.cache.send(:read_entry, refresh_repo_size_key, {}).try(:expires_at)
    expires_at = Time.at(expires_at) - Time.now if expires_at
    expires_at.to_i <= 0 ? 1 : expires_at
  end

  def metrics_score
    radar = last_radar
    return 0 unless radar.present?
    radar.total_score
  end

  def space_quota
    2
  end

  def single_file_limit
    100
  end
end
