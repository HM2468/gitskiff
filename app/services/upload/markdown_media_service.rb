# frozen_string_literal: true

module Upload
  # Uploads one image or video embedded in Markdown to the public images
  # bucket and returns its URL, for the Web editor and API v2 alike. No
  # attach_file record is created — the file only has to exist so the Markdown
  # link resolves.
  #
  # Usage:
  #   result = Upload::MarkdownMediaService.new(current_user, file: params[:file]).call
  #   result.payload[:url]
  class MarkdownMediaService < Service::Base
    # What the Markdown pipeline can display: <img>, plus the video extensions
    # Markdown::Media turns into a <video> player. The object is stored with
    # the type listed here, never with the one the client declares.
    CONTENT_TYPES = {
      '.jpg' => 'image/jpeg', '.jpeg' => 'image/jpeg', '.png' => 'image/png',
      '.gif' => 'image/gif', '.webp' => 'image/webp', '.svg' => 'image/svg+xml',
      '.mp4' => 'video/mp4', '.m4v' => 'video/x-m4v', '.ogv' => 'video/ogg',
      '.webm' => 'video/webm', '.mpg' => 'video/mpeg', '.mpeg' => 'video/mpeg'
    }.freeze

    MAX_SIZE = 25.megabytes

    def initialize(current_user, file:)
      @current_user = current_user
      @file         = file
    end

    def call
      return error(I18n.t('markdown_assets.missing_file')) unless @file.respond_to?(:original_filename)

      content_type = CONTENT_TYPES[File.extname(@file.original_filename.to_s).downcase]
      return error(I18n.t('markdown_assets.invalid_type')) unless content_type

      if @file.size > MAX_SIZE
        max = ActiveSupport::NumberHelper.number_to_human_size(MAX_SIZE)
        return error(I18n.t('markdown_assets.too_large', max:))
      end

      result = ObjectStorage.upload(@file, bucket: :images, content_type:)
      return error(I18n.t('markdown_assets.upload_failed')) if result.blank?

      success(payload: { url: result[:url], name: @file.original_filename.to_s, size: @file.size })
    end
  end
end
