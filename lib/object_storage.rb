# frozen_string_literal: true

# Thin facade over the object storage backend (currently MinioClient, an
# S3-compatible client). Callers deal in bucket symbols and uploaded files,
# not in any storage-provider-specific API — swapping the backend to a
# different S3-compatible provider means changing MinioClient's #s3 client
# construction only, not any caller of this module.
module ObjectStorage
  extend self

  # Uploads `file` (anything responding to #read/#original_filename, e.g. an
  # ActionDispatch::Http::UploadedFile) to the given bucket, stored as
  # `content_type`, and returns { url:, key: } or nil on failure.
  def upload(file, bucket:, content_type:)
    bucket_name = Gitskiff.config.minio.buckets[bucket.to_s]
    return nil if bucket_name.blank?

    client = MinioClient.new
    client.ensure_bucket(bucket_name, public_read: true)

    result = client.upload(
      file.original_filename,
      bucket:       bucket_name,
      body:         file.read,
      content_type:
    )
    return nil if result.blank?

    { url: result[:url], key: result[:id] }
  end
end
