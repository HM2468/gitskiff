# frozen_string_literal: true

class MarkdownAssetsController < ApplicationController
  # POST /markdown_assets
  # An image or video pasted / dropped into a Markdown editor.
  def create
    result = Upload::MarkdownMediaService.new(current_user, file: params[:file]).call
    return render json: { error: result.message }, status: :unprocessable_entity if result.error?

    render json: { url: result.payload[:url] }, status: :created
  end
end
