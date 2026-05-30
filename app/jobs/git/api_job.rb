# frozen_string_literal: true

class Git::ApiJob < ApplicationJob
  queue_as :git_api
  sidekiq_options retry: 0

  ValidationError = Class.new(StandardError)

  def perform(action, obj_id, now, user_id = 0, stat_type = AccessLog::HTTP_ACCESS, ip = '')
    case action
    when 'update_key_visit'
      update_key_visit(obj_id, now)
    when 'create_access_log'
      create_access_log(obj_id, user_id, stat_type, ip)
    when 'delete_events_by_repo'
      delete_events_by_repo(obj_id)
    when 'inc_file_count'
      inc_file_count(obj_id)
    else
      Gitskiff::AppLogger.info "#{self.class.name}##{action}: illegal action"
    end
  rescue => e
    Gitskiff::AppLogger.info "#{self.class.name}##{action}: #{e.message}"
  end

  private

  def inc_file_count(file_id)
    AttachFile.increment_counter(:download_count, file_id)
  end

  def update_key_visit(key_id, now)
    key = Key.find_by(id: key_id)
    return if key.nil?
    key.update_visit(now)
  end

  def create_access_log(repo_id, user_id, stat_type, ip)
    repo = Repo.find_by(id: repo_id)
    return if repo.nil?
    user = User.find_by(id: user_id)
    AccessLog.create_access(repo, user, stat_type, ip)
  end

  def delete_events_by_repo(repo_id)
    Event.where(repo_id:).select(:id).find_in_batches(batch_size: 100) do |es|
      Event.where(id: es.map(&:id)).delete_all
    end
  end
end
