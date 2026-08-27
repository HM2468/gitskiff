# frozen_string_literal: true

module Storages
  # Thin wrapper around the S3-compatible object store (MinioClient today,
  # any S3-compatible service tomorrow — callers never touch MinioClient
  # directly). Uploads to the public "images" bucket used for Markdown-embedded
  # assets and returns a plain public URL.
  class AssetUploader
    def self.upload(file, bucket: Gitskiff.config.minio.buckets['images'])
      new(bucket).upload(file)
    end

    def initialize(bucket)
      @bucket = bucket
    end

    # file: an ActionDispatch::Http::UploadedFile (or anything responding to
    # #read, #original_filename, #content_type).
    # Returns the public URL string, or nil on failure.
    def upload(file)
      client.ensure_bucket(@bucket, public_read: true)

      result = client.upload(
        file.original_filename,
        bucket: @bucket,
        body: file.read,
        content_type: file.content_type
      )
      result && result[:url]
    end

    private

    def client
      @client ||= MinioClient.new
    end
  end
end
