# frozen_string_literal: true

class Files::CleanOrphansJob < ApplicationJob
  queue_as :common
  sidekiq_options retry: 0

  def perform
    client = MinioClient.new

    AttachFile
      .without_attacheable
      .where('created_at < ?', 24.hours.ago)
      .find_each do |af|
        client.delete(af.remote_file_name) if af.remote_file_name.present?
        af.delete
      end
  end
end
