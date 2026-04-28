# encoding: utf-8

# == Schema Information
#
# Table name: namespace_path_histories
#
#  id           :integer          not null, primary key
#  applied_time :datetime         not null
#  deleted      :boolean          default(FALSE), not null
#  disabled     :boolean          default(FALSE), not null
#  used_path    :string(191)      default(""), not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  namespace_id :integer          default(0), not null
#
# Indexes
#
#  idx_nph_on_space_id_and_time          (namespace_id,applied_time)
#  idx_nph_on_used_path_and_time         (used_path,applied_time)
#  uq_nph_on_used_path_and_namespace_id  (used_path,namespace_id) UNIQUE
#

class ResourcePathHistories::NamespacePathHistory < ActiveRecord::Base
  belongs_to :namespace

  after_commit :expire_path_cache

  ORDER_BY_APPLIED_TIME_DESC = 'applied_time DESC'.freeze

  scope :same_paths, ->(used_path) { where('used_path = ? AND disabled IS FALSE AND deleted IS FALSE', used_path).order(ORDER_BY_APPLIED_TIME_DESC) }
  scope :invalid_same_path, ->(used_path, namespace_id) { where('used_path = ? AND namespace_id != ? AND disabled IS FALSE AND deleted IS FALSE', used_path, namespace_id) }
  scope :other_dis_same_path, ->(used_path, namespace_id) { where('used_path = ? AND namespace_id != ? AND disabled IS TRUE AND deleted IS FALSE', used_path, namespace_id).order(ORDER_BY_APPLIED_TIME_DESC) }
  scope :space_available_paths, ->(namespace_id) { where('namespace_id = ? AND disabled IS FALSE AND deleted IS FALSE', namespace_id).order(ORDER_BY_APPLIED_TIME_DESC) }
  scope :space_paths, ->(namespace_id) { where('namespace_id = ?', namespace_id) }
  scope :disabled_space_paths, ->(used_path, namespace_id) { where('used_path = ? AND namespace_id = ? and disabled IS true', used_path, namespace_id) }
  scope :deleted_paths, -> { where('deleted IS true') }

  def expire_path_cache
    ResourcePathHistories::NamespacePathHistory.space_paths(namespace_id).each do |his|
      path_cache_key = CacheKey.namespace_path_history_only_path(his.used_path)
      Rails.cache.delete(path_cache_key)
    end

    space_id_cache_key = CacheKey.namespace_path_history_with_space_id(namespace_id)
    Rails.cache.delete(space_id_cache_key)
  end

  class << self
    include PathHistory

    def get_current_path_by_history(used_path)
      return if used_path.blank?

      begin
        namespace_id = fetch_history_in_same_path(used_path)&.namespace_id
        return if namespace_id.nil?

        return unless is_enable_redirect_space?(namespace_id)
        fetch_history_by_space_id(namespace_id)&.used_path
      rescue => e
        Gitskiff::AppLogger.warn "Get space path by history path: #{used_path} unsuccessful. #{e.message}"
        ''
      end
    end

    def fetch_history_in_same_path(used_path)
      cache_key_only_path = CacheKey.namespace_path_history_only_path(used_path)
      Rails.cache.fetch(cache_key_only_path, expires_in: 1.day) do
        same_paths(used_path)&.first
      end
    end

    def fetch_history_by_space_id(space_id)
      cache_key_with_space_id = CacheKey.namespace_path_history_with_space_id(space_id)
      Rails.cache.fetch(cache_key_with_space_id, expires_in: 1.day) do
        space_available_paths(space_id)&.first
      end
    end

    def disable_other_same_path(used_path, namespace_id, is_delete = false)
      invalid_same_path(used_path, namespace_id).each do |history|
        is_delete ? history.update(disabled: true, deleted: true) : history.update(disabled: true)

        space_repo_ids = Namespace.find_by(id: history.namespace_id)&.repo_ids
        ResourcePathHistories::RepoPathHistory.disable_other_space_repos_paths(used_path, space_repo_ids, is_delete) if space_repo_ids.present?
      end
    end

    def only_disable_other_same_path(used_path, namespace_id)
      invalid_same_path(used_path, namespace_id).each do |history|
        history.update(disabled: true)
      end
    end

    def disable_space_path(space_id, used_path, is_delete = false)
      return if space_id.to_i < 0

      begin
        ActiveRecord::Base.transaction do
          disable_history = space_available_paths(space_id)
          if disable_history.empty? && used_path.present?
            enable_other_same_path(used_path, space_id)
          else
            disable_history.each do |history|
              is_delete ? history.update(disabled: true, deleted: true) : history.update(disabled: true)

              enable_other_same_path(history.used_path, space_id)

              space_repo_ids = Namespace.find_by(id: history.namespace_id)&.repo_ids
              ResourcePathHistories::RepoPathHistory.dis_repos(space_repo_ids) if space_repo_ids.present?
            end
          end
        end
      rescue => e
        # use sentry here
      end
    end

    def enable_other_same_path(used_path, space_id)
      other_his = other_dis_same_path(used_path, space_id).first
      if other_his.present?
        other_his.update(disabled: false)
        space_repo_ids = Namespace.find_by(id: other_his.namespace_id)&.repo_ids
        ResourcePathHistories::RepoPathHistory.enable_in_space_path(history.used_path, space_repo_ids) if space_repo_ids.present?
      end
    end

    def enable_space_path(space_id, used_path)
      return if used_path.blank? || space_id.to_i < 1

      ActiveRecord::Base.transaction do
        enable_space = disabled_space_paths(used_path, space_id).order(ORDER_BY_APPLIED_TIME_DESC)&.first
        return if enable_space.nil?

        enable_space.update(disabled: false)
        disable_other_same_path(enable_space.used_path, enable_space.namespace_id)

        space_repo_ids = Namespace.find_by(id: history.namespace_id)&.repo_ids
        ResourcePathHistories::RepoPathHistory.enable_in_space_path(enable_space.used_path, space_repo_ids) if space_repo_ids.present?
      end
    end

    def save_space_path(space, first_path)
      return if space.nil? || space.path.blank?

      path_history = {
        namespace_id: space.id,
        disabled: false,
        deleted: false
      }
      if first_path.present? && !space.path_histories&.exists?
        first_path_history_param = path_history.merge({ used_path: first_path })
        save_or_update(first_path_history_param)
        disable_other_same_path(first_path, space.id)
      end
      applied_path_history_param = path_history.merge({ used_path: space.path })
      save_or_update(applied_path_history_param)
      disable_other_same_path(space.path, space.id)
    end

    def save_or_update(history_param)
      return if history_param.nil? || history_param[:used_path].blank? || history_param[:namespace_id].to_i < 0

      unique_keys = build_uq_param(history_param[:used_path], history_param[:namespace_id])
      exist_history = find_or_initialize_by(unique_keys)
      if exist_history.id.to_i > 0
        history_param.merge!({ applied_time: DateTime.now })
        exist_history.update(history_param)
      else
        save_new_or_boundary_data(exist_history, history_param)
      end
    end

    def build_uq_param(used_path, namespace_id)
      {
        used_path:,
        namespace_id:
      }
    end

    def save_new_or_boundary_data(init_data, history_param)
      return nil if history_param[:namespace_id].to_i <= 0

      boundary_record = nil
      threshold = get_change_path_threshold
      boundary_record = space_available_paths(history_param[:namespace_id]).offset(threshold - 1).first if threshold > 1
      record_new_or_boundary_data(init_data, boundary_record, history_param)
    end
  end
end
