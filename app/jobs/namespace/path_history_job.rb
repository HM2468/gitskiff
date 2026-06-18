# frozen_string_literal: true

class Namespace::PathHistoryJob < ApplicationJob
  queue_as :path_history
  sidekiq_options retry: 2

  PATH_KEY = 'path'.freeze
  RECYCLE_SUFFIX = '_recycle'.freeze

  def perform(action, *arg)
    send(action, *arg)
  end

  private

  def record_path_history(namespace_id, previous_changes, space_path, option)
    return unless ResourcePathHistories::NamespacePathHistory.redirect_enabled_for_space?(namespace_id)

    return if space_path.end_with?(RECYCLE_SUFFIX)

    namespace = Namespace.find_by_id(namespace_id)
    case option.to_sym
    when :destroy
      ResourcePathHistories::NamespacePathHistory.disable_space_path(namespace_id, space_path, true)
    when :update
      prev_path = previous_path(previous_changes)
      namespace&.save_path_history(prev_path) if prev_path.present?
      Teams::Admin::LfsService.new.rename_repo_path(namespace.id, namespace.path, prev_path) if prev_path.present?
    when :create
      ResourcePathHistories::NamespacePathHistory.only_disable_other_same_path(namespace.path, namespace.id) if namespace.present?
    else
      nil
    end
  rescue => e
    # use sentry here
  end

  def previous_path(previous_changes)
    return '' if previous_changes.nil? || !previous_changes.has_key?(PATH_KEY)

    previous_path = previous_changes[PATH_KEY]&.first
    path = previous_changes[PATH_KEY]&.last

    (previous_path.present? && path.present? && previous_path != path) ? previous_path : ''
  end
end
