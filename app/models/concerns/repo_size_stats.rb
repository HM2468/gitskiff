# repo_size is the on-disk size of the repository in KiB, a reference value:
# counting it is a `du` over the whole repository directory (Gitaly
# RepositorySize), too expensive for every push. A repository is counted
# when it is imported, first pushed, cleared or garbage collected (through
# async_update_size), and otherwise once a week by Repos::SizeStatsWeeklyJob.
module RepoSizeStats
  extend ActiveSupport::Concern

  def repo_lang_stats_key
    "repo_lang_stats_key_#{id}"
  end

  # Counts the size now and writes it to repo_size
  def recount_size
    update_column(:repo_size, repository.size)
  end

  def update_lang_stats
    Rails.cache.fetch(repo_lang_stats_key, expires_in: 1.day) do
      Repos::StatsJob.perform_later('lang_stats', id)
    end
  end

  def async_update_size
    Repos::StatsJob.perform_later('count_repo_size', id)
  end

  def metrics_score
    radar = last_radar
    return 0 unless radar.present?
    radar.total_score
  end

  def single_file_limit
    100
  end
end
