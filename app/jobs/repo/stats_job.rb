# frozen_string_literal: true

class Repo::StatsJob < ApplicationJob
  queue_as :repo
  sidekiq_options retry: 3

  def perform(action, *arg)
    send(action, *arg)
  end

  private

  def count_repo_size(repo_id, del_or_trans = nil)
    return unless repo = Repo.find_by(id: repo_id)

    count_repo_size_sync(repo)
    repo.repo_size_refreshed
  end

  def count_repo_size_sync(repo)
    size = repo.repository.size
    repo_info = RepoInfo.find_or_create_by(repo_id: repo.id)
    repo_info.update_attribute(:repo_size, size)
    repo.space_limit_m
  end

  def commits_count(repo_id, del_or_trans = nil)
    return unless repo = Repo.find_by(id: repo_id)

    commit_count = repo.repository.commit_count
    repo_info = RepoInfo.find_or_create_by(repo_id:)
    repo_info.update_attribute(:commits_count, commit_count)
    commit_count
  rescue
    0
  end

  def files_count(repo_id, del_or_trans = nil)
    return unless repo = Repo.find_by(id: repo_id)

    files_count = repo.repository.stats.files_count
    repo_info = RepoInfo.find_or_create_by(repo_id:)
    repo_info.update_attribute(:files_count, files_count)
  rescue
    0
  end

  def lang_stats(repo_id, del_or_trans = nil)
    return unless repo = Repo.find_by(id: repo_id)

    languages_with_color = repo.repository.languages_with_color
    repo.update_attribute(:lang_stats, languages_with_color)
  end

  def update_default_branch(repo_id, default_branch)
    repo = Repo.find_by(id: repo_id)
    return if repo.nil?
    old_default_branch = repo.default_branch
    repo.update_default_branch(default_branch)
    Gitskiff::AppLogger.info("mirror repo default branch has change #{old_default_branch}->#{repo.default_branch}")
  rescue => e
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__} raise. #{e.message}"
  end
end
