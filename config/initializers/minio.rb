# frozen_string_literal: true

# Ensure required MinIO buckets exist on startup.
# The images bucket is set to public-read so Markdown-embedded image URLs
# can be served directly without presigned tokens.
Rails.application.config.after_initialize do
  next unless Gitskiff.config.minio['enabled']

  begin
    client = MinioClient.new
    images_bucket = Gitskiff.config.minio.buckets['images']
    client.ensure_bucket(images_bucket, public_read: true)
  rescue => e
    Gitskiff::AppLogger.error "MinIO bucket initialization failed: #{e.message}"
  end
end
