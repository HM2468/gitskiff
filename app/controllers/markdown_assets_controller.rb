# frozen_string_literal: true

class MarkdownAssetsController < ApplicationController
  before_action :authenticate_user!

  MAX_SIZE = 25.megabytes

  # Only extensions the Markdown renderer can actually display: image tags
  # rendered as <img>, plus the video extensions MediaLinkFilter
  # (lib/banzai/filter/media_link_filter.rb) upgrades an <img src="*.mp4">
  # into a <video> player.
  IMAGE_EXT = %w[.jpg .jpeg .png .gif .webp .svg].freeze
  VIDEO_EXT = %w[.mp4 .m4v .ogv .webm .mpg .mpeg].freeze
  ALLOWED_EXT = (IMAGE_EXT + VIDEO_EXT).freeze

  # POST /markdown_assets
  # Uploads an image/video for Markdown embedding and returns its public
  # URL. Not tied to any attachable record — nothing is persisted beyond
  # the object store.
  def create
    upload = params[:file]
    return render json: { error: t('markdown_assets.missing_file') }, status: :unprocessable_entity if upload.blank?

    ext = File.extname(upload.original_filename.to_s).downcase
    unless ALLOWED_EXT.include?(ext)
      return render json: { error: t('markdown_assets.invalid_type') }, status: :unprocessable_entity
    end

    if upload.size > MAX_SIZE
      return render json: {
        error: t('markdown_assets.too_large', max: helpers.number_to_human_size(MAX_SIZE))
      }, status: :unprocessable_entity
    end

    url = Storages::AssetUploader.upload(upload)
    return render json: { error: t('markdown_assets.upload_failed') }, status: :unprocessable_entity if url.blank?

    render json: { url: }, status: :created
  end
end
