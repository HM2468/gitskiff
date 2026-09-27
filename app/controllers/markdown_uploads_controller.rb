# frozen_string_literal: true

# Uploads a single image or video pasted/dropped into a Markdown editor and
# returns its public URL for immediate embedding (see Upload::MarkdownMediaService).
class MarkdownUploadsController < ApplicationController
  before_action :authenticate_user!

  # POST /markdown/uploads
  def create
    result = Upload::MarkdownMediaService.new(current_user, file: params[:file]).call
    return render json: { error: result.message }, status: :unprocessable_entity if result.error?

    render json: { url: result.payload[:url] }, status: :created
  end
end
