module Avatarizable
  extend ActiveSupport::Concern

  ALLOWED_CONTENT_TYPES = %w[image/jpeg image/png image/gif image/webp].freeze
  MAX_SIZE = 5.megabytes

  def avatar_url
    v = read_attribute(:avatar).presence
    return v if v&.start_with?('/', 'http')
    nil
  end

  # Upload an avatar file (ActionDispatch::Http::UploadedFile) to MinIO
  # and persist the URL to the avatar column.
  # Returns true on success, false on failure.
  # Sets errors[:avatar] on validation failure so callers can surface the message.
  def upload_avatar(file)
    unless file.respond_to?(:read)
      errors.add(:avatar, :blank)
      return false
    end

    unless ALLOWED_CONTENT_TYPES.include?(file.content_type)
      errors.add(:avatar, :invalid)
      return false
    end

    if file.size > MAX_SIZE
      errors.add(:avatar, :too_large)
      return false
    end

    ext    = File.extname(file.original_filename).downcase.presence || '.jpg'
    bucket = Gitskiff.config.minio.buckets['images']
    key    = "avatars/#{self.class.name.underscore}/#{id}_#{Time.current.to_i}#{ext}"

    client = MinioClient.new
    client.ensure_bucket(bucket)

    result = client.upload(
      file.original_filename,
      bucket:,
      key:,
      body:         file.read,
      content_type: file.content_type
    )

    return false unless result

    update_column(:avatar, "/images/#{bucket}/#{key}")
  end

  def remove_avatar!
    update_column(:avatar, nil)
  end
end
