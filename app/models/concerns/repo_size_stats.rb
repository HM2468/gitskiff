module RepoSizeStats
  extend ActiveSupport::Concern

  def count_repo_size_key
    "count_repo_size_key_#{id}"
  end

  def repo_lang_stats_key
    "repo_lang_stats_key_#{id}"
  end

  def repo_size_without_recount
    repo_size
  end

  def update_lang_stats
    return if lang_stats.blank? && fork?

    Rails.cache.fetch(repo_lang_stats_key, expires_in: 1.day) do
      Repo::StatsJob.perform_later('lang_stats', id)
    end
  end

  def async_update_size
    Repo::StatsJob.perform_later('count_repo_size', id)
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
