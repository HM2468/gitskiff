# frozen_string_literal: true

module Upload
  # Uploads one image or video embedded in Markdown to the public images
  # bucket and returns its URL. No attach_file record is created — the file
  # only has to exist so the Markdown link resolves.
  #
  # Usage:
  #   result = Upload::MarkdownMediaService.new(current_user, file: params[:file]).call
  #   result.payload[:url]
  class MarkdownMediaService < Service::Base
    # Keep in sync with what the Markdown render pipeline can display:
    # SanitizationFilter allows <img>, and MediaLinkFilter upgrades an <img>
    # whose src ends in one of these video extensions into a <video> player.
    IMAGE_EXT   = %w[.png .jpg .jpeg .gif .webp .svg].freeze
    VIDEO_EXT   = %w[.mp4 .mov .webm].freeze
    ALLOWED_EXT = (IMAGE_EXT + VIDEO_EXT).freeze

    MAX_SIZE = 25.megabytes

    def initialize(current_user, file:)
      @current_user = current_user
      @file         = file
    end

    def call
      return error('Missing file') if @file.blank?

      ext = File.extname(@file.original_filename.to_s).downcase
      return error("Unsupported file type: #{ext}") unless ALLOWED_EXT.include?(ext)
      return error("File too large (max #{MAX_SIZE / 1.megabyte}MB)") if @file.size > MAX_SIZE

      result = ObjectStorage.upload(@file, bucket: :images)
      return error('Upload failed') if result.blank?

      success(payload: { url: result[:url], name: @file.original_filename.to_s, size: @file.size })
    end
  end
end
