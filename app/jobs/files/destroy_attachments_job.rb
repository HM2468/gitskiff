# frozen_string_literal: true

# Deletes AttachFile records and their MinIO objects asynchronously.
class Files::DestroyAttachmentsJob < ApplicationJob
  queue_as :common
  sidekiq_options retry: 3

  def perform(attach_file_ids, remote_file_names)
    client = MinioClient.new

    remote_file_names.each do |path|
      client.delete(path) if path.present?
    rescue => e
      Gitskiff::AppLogger.error "#{self.class.name}: failed to delete #{path}: #{e.message}"
    end

    AttachFile.where(id: attach_file_ids).delete_all
  end
end
