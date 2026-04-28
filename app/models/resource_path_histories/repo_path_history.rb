# encoding: utf-8

# == Schema Information
#
# Table name: repo_path_histories
#
#  id                     :integer          not null, primary key
#  applied_time           :datetime         not null
#  belongs_namespace_path :string(191)      default(""), not null
#  deleted                :boolean          default(FALSE), not null
#  disabled               :boolean          default(FALSE), not null
#  used_path              :string(191)      default(""), not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  repo_id                :integer          default(0), not null
#
# Indexes
#
#  idx_pph_on_upath_and_time            (used_path,applied_time)
#  idx_rph_on_repo_id_and_time          (repo_id,applied_time)
#  uq_rph_on_bnspath_and_upath_and_rid  (belongs_namespace_path,used_path,repo_id) UNIQUE
#

class ResourcePathHistories::RepoPathHistory < ActiveRecord::Base
  belongs_to :repo

  after_commit :expire_path_cache

  ORDER_BY_APPLIED_TIME_DESC = 'applied_time DESC'.freeze

  scope :available_history, -> { where('disabled IS false and deleted IS false') }
  scope :only_disabled_history, -> { where('disabled IS true and deleted IS false') }
  scope :deleted_history, -> { where('deleted IS true') }
  scope :repos_history, ->(repo_ids) { where('repo_id IN (:ids)', ids: repo_ids) }
  scope :invalid_repos_history, ->(space_path, path) { available_history.where('belongs_namespace_path = ? AND used_path = ?', space_path, path) }
  scope :other_same_path_history, ->(space_path, path, pro_id) { where('belongs_namespace_path = ? AND used_path = ? and repo_id != ?', space_path, path, pro_id) }
  scope :repos_history_in_space_path, ->(space_path, repo_ids) { repos_history(repo_ids).where('belongs_namespace_path = ?', space_path) }
  scope :repo_paths, ->(repo_id) { where('repo_id = ?', repo_id) }

  def expire_path_cache
    ResourcePathHistories::RepoPathHistory.repo_paths(repo_id).each do |his|
      key_with_space = CacheKey.repo_path_history_with_space(his.belongs_namespace_path, his.used_path)
      Rails.cache.delete(key_with_space)
    end

    key_with_repo_id = CacheKey.repo_path_history_with_repo_id(repo_id)
    Rails.cache.delete(key_with_repo_id)
  end

  class << self
    include PathHistory

    def disable_other_space_repos_paths(space_path, other_repo_ids, is_delete = false)
      repos_history(other_repo_ids).where(belongs_namespace_path: space_path).each do |his|
        is_delete ? his.update(disabled: true, deleted: true) : his.update(disabled: true)

        enable_other_same_path_repo(his.belongs_namespace_path, his.used_path, his.repo_id)
      end
    end

    def disable_other_repo_history(space_path, used_path, current_repo_id, is_delete = false)
      invalid_repos_history(space_path, used_path).where('repo_id != ?', current_repo_id).each do |his|
        is_delete ? his.update(disabled: true, deleted: true) : his.update(disabled: true)
      end
    end

    def dis_repos(repo_ids, is_delete = false)
      ResourcePathHistories::RepoPathHistory.transaction do
        repos_history(repo_ids).each do |pro_his|
          is_delete ? pro_his.update(disabled: true, deleted: true) : pro_his.update(disabled: true)

          enable_other_same_path_repo(pro_his.belongs_namespace_path, pro_his.used_path, pro_his.repo_id)
        end
      end
    end

    def disable_repo(repo_id, space_path, path, is_delete = false)
      ResourcePathHistories::RepoPathHistory.transaction do
        disable_histories = repo_paths(repo_id)
        if disable_histories.empty? && space_path.present? && path.present?
          enable_other_same_path_repo(space_path, path, repo_id)
        else
          disable_histories.each do |pro_his|
            is_delete ? pro_his.update(disabled: true, deleted: true) : pro_his.update(disabled: true)

            enable_other_same_path_repo(pro_his.belongs_namespace_path, pro_his.used_path, pro_his.repo_id)
          end
        end
      end
    end

    def enable_in_space_path(space_path, repo_ids)
      return if space_path.blank? || repo_ids.nil?

      repos_history_in_space_path(space_path, repo_ids).only_disabled_history.each do |pro_his|
        pro_his.update(disabled: false)
        disable_other_repo_history(space_path, pro_his.used_path, pro_his.repo_id)
      end
    end

    def enable_other_same_path_repo(space_path, used_path, excluded_repo_id)
      enable_other_pro = other_same_path_history(space_path, used_path, excluded_repo_id)
                           .where(deleted: false)
                           .order(ORDER_BY_APPLIED_TIME_DESC).first
      enable_other_pro.update(disabled: false) if enable_other_pro.present?
    end

    def get_real_path_by_history(space_path, repo_path)
      repo_path_history = get_repo_history_path(space_path, repo_path)
      return if repo_path_history.nil?

      return unless is_enable_redirect_repo?(repo_path_history.repo_id)

      current_repo_path = fetch_real_history_by_repo_id(repo_path_history.repo_id)

      return if current_repo_path.nil? || current_repo_path.belongs_namespace_path.blank? || current_repo_path.used_path.blank?
      { repo_id: current_repo_path.repo_id, belongs_namespace_path: current_repo_path.belongs_namespace_path, used_path: current_repo_path.used_path }
    end

    def valid_history_repo_path?(belongs_space_path, repo_path)
      get_repo_history_path(belongs_space_path, repo_path).present?
    end

    def get_repo_history_path(belongs_space_path, repo_path)
      return if belongs_space_path.blank? || repo_path.blank?

      record_cache_key = CacheKey.repo_path_history_with_space(belongs_space_path, repo_path)
      Rails.cache.fetch(record_cache_key, expires_in: 1.day) do
        ResourcePathHistories::RepoPathHistory.where(belongs_namespace_path: belongs_space_path, used_path: repo_path, disabled: false, deleted: false)
          .order(ORDER_BY_APPLIED_TIME_DESC).first
      end
    end

    def fetch_real_history_by_repo_id(repo_id)
      record_cache_key = CacheKey.repo_path_history_with_repo_id(repo_id)
      Rails.cache.fetch(record_cache_key, expires_in: 1.day) do
        ResourcePathHistories::RepoPathHistory.where(repo_id:, disabled: false, deleted: false)
          .order(ORDER_BY_APPLIED_TIME_DESC).first
      end
    end

    def save_space_repos_paths(space, first_space_path)
      return if space.nil?

      repo_id_paths = space.repos&.pluck(:id, :path)
      return unless repo_id_paths.present?

      repo_id_paths.each do |id_path|
        repo_id, repo_path = id_path[0], id_path[1]
        repo_path_history_param = init_record_param(repo_id)
        repo_path_history_param.merge!({ used_path: repo_path })

        if first_space_path.present? && !repo_paths(repo_id).exists?
          first_path_history = repo_path_history_param.merge({ belongs_namespace_path: first_space_path })
          save_or_update(first_path_history)
          disable_other_repo_history(first_space_path, repo_path, repo_id)
        end
        applied_path_history = repo_path_history_param.merge({ belongs_namespace_path: space.path })
        save_or_update(applied_path_history)
        disable_other_repo_history(space.path, repo_path, repo_id)
      end
    end

    def record_repo_paths(repo_paths)
      return if !repo_paths&.is_a?(Array) || repo_paths.empty?

      ResourcePathHistories::RepoPathHistory.transaction do
        repo_paths.each do |repo_path_param|
          next if invalid_param?(repo_path_param)

          repo_id = repo_path_param[:repo_id].to_i
          namespace_path = repo_path_param[:belongs_namespace_path]
          used_path = repo_path_param[:used_path]

          applied_path_history_param = init_record_param(repo_id)
          applied_path_history_param.merge!(repo_path_param)
          save_or_update(applied_path_history_param)
          disable_other_repo_history(namespace_path, used_path, repo_id)
        end
      end
    end

    def save_or_update(history_param)
      unique_param = repo_unique_param(history_param[:repo_id], history_param[:belongs_namespace_path], history_param[:used_path])
      path_history = find_or_initialize_by(unique_param)
      if path_history.id.to_i > 0
        history_param.merge!({ applied_time: DateTime.now })
        path_history.update(history_param)
      else
        save_new_or_boundary_data(path_history, history_param)
      end
    end

    def init_record_param(repo_id)
      {
        repo_id:,
        disabled: false,
        deleted: false
      }
    end

    def repo_unique_param(repo_id, belongs_space_path, used_path)
      {
        repo_id:,
        belongs_namespace_path: belongs_space_path,
        used_path:
      }
    end

    def save_new_or_boundary_data(init_data, history_param)
      return nil if history_param[:repo_id].to_i <= 0

      boundary_record = nil
      threshold = get_change_path_threshold
      boundary_record = available_history.where(repo_id: history_param[:repo_id]).order(ORDER_BY_APPLIED_TIME_DESC).offset(threshold - 1).first if threshold > 1

      record_new_or_boundary_data(init_data, boundary_record, history_param)
    end

    def invalid_param?(repo_path_param)
      repo_path_param[:repo_id].to_i <= 0 || repo_path_param[:belongs_namespace_path].blank? || repo_path_param[:used_path].blank?
    end

    def valid_repo_history?(repo_history_path)
      repo_history_path.present? && repo_history_path[:repo_id].to_i > 0 && repo_history_path[:belongs_namespace_path].present? && repo_history_path[:used_path].present?
    end
  end
end
