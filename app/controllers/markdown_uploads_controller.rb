# frozen_string_literal: true

# Uploads a single image or video pasted/dropped into a Markdown editor and
# returns its public URL for immediate embedding (no attach_file DB record —
# the file just needs to exist in the public images bucket so the returned
# Markdown link resolves). Storage goes through MinioClient, a generic
# S3-compatible client, so this works against MinIO or any S3-compatible
# endpoint without change.
class MarkdownUploadsController < ApplicationController
  before_action :authenticate_user!

  # Keep in sync with what the Markdown render pipeline can actually display:
  # SanitizationFilter allows <img>, and MediaLinkFilter upgrades an <img>
  # whose src ends in one of these video extensions into a <video> player.
  IMAGE_EXT = %w[.png .jpg .jpeg .gif .webp .svg].freeze
  VIDEO_EXT = %w[.mp4 .mov .webm].freeze
  ALLOWED_EXT = IMAGE_EXT + VIDEO_EXT

  MAX_SIZE = 25.megabytes

  # POST /markdown/uploads
  def create
    upload = params[:file]
    return render json: { error: 'Missing file' }, status: :unprocessable_entity if upload.blank?

    ext = File.extname(upload.original_filename.to_s).downcase
    unless ALLOWED_EXT.include?(ext)
      return render json: { error: "Unsupported file type: #{ext}" }, status: :unprocessable_entity
    end

    if upload.size > MAX_SIZE
      return render json: { error: "File too large (max #{MAX_SIZE / 1.megabyte}MB)" }, status: :unprocessable_entity
    end

    result = ObjectStorage.upload(upload, bucket: :images)
    return render json: { error: 'Upload failed' }, status: :unprocessable_entity if result.blank?

    render json: { url: result[:url] }, status: :created
  end
end
