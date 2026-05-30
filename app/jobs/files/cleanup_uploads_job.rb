# frozen_string_literal: true

# Cleans up temporary AttachFiles (attach_type: 'GitUpload') that were staged
# but never committed. Scheduled 1 hour after the first file is staged for a
# given user + namespace session. Reads staged IDs from Redis.
class Files::CleanupUploadsJob < ApplicationJob
  queue_as :common
  sidekiq_options retry: 3

  TTL = 1.hour

  def perform(user_id, namespace_type, namespace_id)
    key = self.class.redis_key(user_id, namespace_type, namespace_id)
    ids = Sidekiq.redis { |r| r.smembers(key) }.map(&:to_i)
    return if ids.empty?

    attach_files = AttachFile.where(id: ids, user_id:)
    remote_names = attach_files.pluck(:remote_file_name).compact
    attach_file_ids = attach_files.pluck(:id)

    Files::DestroyAttachmentsJob.perform_later(attach_file_ids, remote_names)
    Sidekiq.redis { |r| r.del(key) }
  end

  class << self
    def redis_key(user_id, namespace_type, namespace_id)
      "git_upload_staged:#{user_id}:#{namespace_type}:#{namespace_id}"
    end

    def register(user_id, namespace_type, namespace_id, attach_file_id)
      key          = redis_key(user_id, namespace_type, namespace_id)
      schedule_key = "#{key}:scheduled"

      Sidekiq.redis do |r|
        r.sadd(key, attach_file_id.to_s)
        r.expire(key, (TTL + 10.minutes).to_i)

        unless r.exists(schedule_key) > 0
          r.set(schedule_key, '1', ex: (TTL + 10.minutes).to_i)
          set(wait: TTL).perform_later(user_id, namespace_type, namespace_id)
        end
      end
    end

    def deregister(user_id, namespace_type, namespace_id, attach_file_ids)
      key = redis_key(user_id, namespace_type, namespace_id)
      Sidekiq.redis { |r| r.srem(key, attach_file_ids.map(&:to_s)) }
    end
  end
end
